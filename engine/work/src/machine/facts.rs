//! An explicit, app-only Mac reading. Never collect a device identifier.
use super::{Engine, MachineRunner, PMSET, SYSCTL, args, now_ms, runner::Ran};
use bastion_core::{EngineError, limits::DEVICE_NAME_MAX};
use bastion_protocol::pb::{ErrorCode, MachineFacts};

fn hardware(text: &str, facts: &mut MachineFacts) -> bool {
    let lines: Vec<_> = text.lines().map(str::trim).collect();
    let [model, cpu, cores, bytes, version] = lines.as_slice() else {
        return false;
    };
    let digit = |s: &str| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit());
    let Some((family, revision)) = model.split_once(',') else {
        return false;
    };
    if model.len() > DEVICE_NAME_MAX
        || !family.contains("Mac")
        || !family.bytes().all(|b| b.is_ascii_alphanumeric())
        || !digit(revision)
        || cpu.is_empty()
        || cpu.len() > DEVICE_NAME_MAX
        || !cpu.bytes().all(|b| b.is_ascii_alphanumeric() || b" ()@.-".contains(&b))
        || version.len() > DEVICE_NAME_MAX
        || !version.contains('.')
        || !version.split('.').all(digit)
        || !digit(cores)
        || !digit(bytes)
    {
        return false;
    }
    let (Ok(cores), Ok(bytes)) = (cores.parse::<u32>(), bytes.parse::<u64>()) else {
        return false;
    };
    if cores == 0 || bytes == 0 {
        return false;
    }
    facts.model_identifier = model.to_string();
    facts.processor = cpu.to_string();
    facts.physical_cores = cores;
    facts.memory_bytes = bytes;
    facts.os_version = version.to_string();
    true
}

fn power(text: &str, facts: &mut MachineFacts) -> bool {
    let mut lines = text.lines();
    facts.on_battery = match lines.next().map(str::trim) {
        Some("Now drawing from 'Battery Power'") => Some(true),
        Some("Now drawing from 'AC Power'") => Some(false),
        _ => None,
    };
    let mut batteries = lines.map(str::trim_start).filter(|line| line.starts_with("-InternalBattery-"));
    if let Some(line) = batteries.next() {
        if batteries.next().is_none() {
            facts.battery_percent = line
                .split_once("%;")
                .and_then(|(start, _)| start.split_whitespace().next_back())
                .filter(|s| s.bytes().all(|b| b.is_ascii_digit()))
                .and_then(|s| s.parse().ok())
                .filter(|n| *n <= 100);
        }
        if facts.battery_percent.is_none() {
            tracing::warn!("ambiguous or missing internal battery percentage");
        }
    }
    facts.on_battery.is_some() || facts.battery_percent.is_some()
}

fn read(result: Result<Ran, EngineError>, program: &str, parse: fn(&str, &mut MachineFacts) -> bool, facts: &mut MachineFacts) {
    match result {
        Ok(ran) if !ran.ok() => tracing::warn!(program, status = ?ran.code, "Mac details command failed"),
        Ok(ran) if !parse(&ran.stdout, facts) => tracing::warn!(program, "unrecognized Mac details response"),
        Ok(_) => {}
        Err(error) => tracing::warn!(program, code = ?error.code, "could not run Mac details command"),
    }
}

async fn facts(runner: &dyn MachineRunner) -> Result<MachineFacts, EngineError> {
    if runner.os() != "macos" {
        return Err(EngineError::new(
            ErrorCode::FailedPrecondition,
            "Machine details are available on macOS only.",
        ));
    }
    let names = args(&[
        "-n",
        "hw.model",
        "machdep.cpu.brand_string",
        "hw.physicalcpu",
        "hw.memsize",
        "kern.osproductversion",
    ]);
    let query = args(&["-g", "batt"]);
    let (specs, source) = tokio::join!(runner.run(SYSCTL, &names), runner.run(PMSET, &query));
    let mut result = MachineFacts::default();
    read(specs, SYSCTL, hardware, &mut result);
    read(source, PMSET, power, &mut result);
    if result == MachineFacts::default() {
        return Err(EngineError::new(
            ErrorCode::FailedPrecondition,
            "This Mac did not report hardware or power details.",
        ));
    }
    result.measured_ms = now_ms();
    Ok(result)
}

impl Engine {
    pub(crate) async fn read_machine_facts(&self) -> Result<MachineFacts, EngineError> {
        facts(&*self.machine_runner()).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::machine::runner::fake::FakeRunner;

    const MAC: &str = "Mac16,3\nApple M4\n10\n17179869184\n15.4.1\n";
    const BATTERY: &str = "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1234567)\t72%; discharging; present: true\n";

    #[tokio::test]
    async fn e3707_only_measured_facts_survive_the_read() -> Result<(), EngineError> {
        let runner = FakeRunner::mac();
        runner.said(SYSCTL, 0, MAC, "");
        runner.said(PMSET, 0, BATTERY, "");
        let report = facts(&runner).await?;
        assert!(report.measured_ms > 0);
        assert_eq!(report.model_identifier, "Mac16,3");
        assert_eq!(report.processor, "Apple M4");
        assert_eq!(report.physical_cores, 10);
        assert_eq!(report.memory_bytes, 17_179_869_184);
        assert_eq!(report.os_version, "15.4.1");
        assert_eq!(report.on_battery, Some(true));
        assert_eq!(report.battery_percent, Some(72));
        assert!(!format!("{report:?}").contains("1234567"));
        assert_eq!(runner.log().len(), 2);
        Ok(())
    }

    #[tokio::test]
    async fn e3707_never_report_successful_data_for_a_failed_command() -> Result<(), EngineError> {
        let runner = FakeRunner::mac();
        runner.said(SYSCTL, 1, MAC, "unrelated");
        runner.said(PMSET, 0, "Now drawing from 'AC Power'\n", "");
        let report = facts(&runner).await?;
        assert_eq!(report.on_battery, Some(false));
        assert!(report.battery_percent.is_none());
        assert!(report.processor.is_empty());
        runner.said(PMSET, 2, BATTERY, "unrelated");
        assert!(
            matches!(facts(&runner).await, Err(err) if err.code == ErrorCode::FailedPrecondition && !err.message.contains("unrelated"))
        );
        let linux = FakeRunner {
            os: "linux",
            ..Default::default()
        };
        assert!(facts(&linux).await.is_err());
        assert!(linux.log().is_empty());
        Ok(())
    }

    #[test]
    fn e3707_ambiguous_malformed_or_unsupported_data_stays_unknown() {
        for text in [
            MAC.replace("10\n", "0\n"),
            MAC.replace("M4", "M4\nextra"),
            MAC.replace("15.4.1", "unknown"),
            MAC.replace("Mac16,3", "/Mac16,3"),
        ] {
            let mut result = MachineFacts::default();
            assert!(!hardware(&text, &mut result));
            assert_eq!(result, MachineFacts::default());
        }
        for text in [BATTERY.repeat(2), BATTERY.replace("72%", "101%"), BATTERY.replace("72%", "-1%")] {
            let mut result = MachineFacts::default();
            assert!(power(&text, &mut result));
            assert!(result.battery_percent.is_none());
        }
        let mut result = MachineFacts::default();
        assert!(power(
            &BATTERY.replace("Battery Power", "UPS Power").replace("72%", "0%"),
            &mut result
        ));
        assert_eq!(result.on_battery, None);
        assert_eq!(result.battery_percent, Some(0));
    }
}
