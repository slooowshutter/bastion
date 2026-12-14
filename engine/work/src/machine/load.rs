//! E3693. One bounded series per engine, started on demand. Only the baseline
//! for the next processor estimate contains process identifiers.
use super::{Engine, MachineRunner, Proc, now_ms, processes, system};
use crate::helpers::{blocking, lock};
use bastion_core::EngineError;
use bastion_core::limits::{HOT_SAMPLE_EVERY, MACHINE_LOAD_HISTORY};
use bastion_protocol::pb::{MachineLoad, MachineLoadSample};
use std::collections::{HashMap, VecDeque};

const STEP: u64 = HOT_SAMPLE_EVERY.as_millis() as u64;
const WINDOW: u64 = MACHINE_LOAD_HISTORY.as_millis() as u64;

#[derive(Default)]
pub(super) struct History {
    pub(super) samples: VecDeque<MachineLoadSample>,
    baseline: HashMap<u32, Option<Counters>>,
}

struct Counters {
    uid: u32,
    age_ms: u64,
    cpu_ms: u64,
}

fn counters(list: &[Proc]) -> HashMap<u32, Option<Counters>> {
    let mut result = HashMap::new();
    for p in list {
        result
            .entry(p.pid)
            .and_modify(|previous| *previous = None)
            .or_insert(Some(Counters {
                uid: p.uid,
                age_ms: p.age_ms,
                cpu_ms: p.cpu_ms,
            }));
    }
    result
}

impl History {
    fn prune(&mut self, now: u64) {
        if self.samples.back().is_some_and(|s| s.at_ms > now) {
            self.samples.clear();
            self.baseline.clear();
        }
        let oldest = now.saturating_sub(WINDOW);
        while self.samples.front().is_some_and(|s| s.at_ms <= oldest) {
            self.samples.pop_front();
        }
        if self.samples.is_empty() {
            self.baseline.clear();
        }
    }

    fn processor(&self, at_ms: u64, next: &HashMap<u32, Option<Counters>>, cpus: usize) -> Option<u32> {
        let elapsed = at_ms.checked_sub(self.samples.back()?.at_ms)?;
        if !(STEP..STEP + STEP).contains(&elapsed) || cpus == 0 {
            return None;
        }
        let mut total = None;
        for (pid, current) in next {
            let (Some(new), Some(Some(old))) = (current, self.baseline.get(pid)) else {
                continue;
            };
            if old.uid != new.uid || new.age_ms <= elapsed || new.age_ms < old.age_ms {
                continue;
            }
            if let Some(used) = new.cpu_ms.checked_sub(old.cpu_ms) {
                *total.get_or_insert(0_u128) += u128::from(used);
            }
        }
        let capacity = u128::from(elapsed) * cpus as u128;
        Some(((total? * 100 + capacity / 2) / capacity).min(100) as u32)
    }

    fn push(&mut self, mut sample: MachineLoadSample, list: &[Proc], cpus: usize) {
        self.prune(sample.at_ms);
        if self.samples.back().is_some_and(|last| sample.at_ms - last.at_ms < STEP) {
            return;
        }
        let next = counters(list);
        sample.processor_percent = self.processor(sample.at_ms, &next, cpus);
        self.baseline = next;
        self.samples.push_back(sample);
    }

    fn snapshot(&mut self, now: u64) -> MachineLoad {
        self.prune(now);
        MachineLoad {
            measured_ms: now,
            samples: self.samples.iter().copied().collect(),
        }
    }
}

impl Engine {
    /// The caller holds the machine's sample line. Regular hot checks add no
    /// extra work until a client requests the first reading.
    pub(super) async fn record_load(&self, runner: &dyn MachineRunner, list: &[Proc], at_ms: u64) -> Result<(), EngineError> {
        if lock(&self.machine().load)
            .samples
            .back()
            .is_some_and(|s| s.at_ms <= at_ms && at_ms - s.at_ms < STEP)
        {
            return Ok(());
        }
        let count = u32::try_from(list.len()).map_err(|error| EngineError::internal("process count", error))?;
        if count == 0 {
            return Err(EngineError::internal("machine load", "no processes in the sample"));
        }
        let readings = blocking(|| {
            std::thread::available_parallelism()
                .map(usize::from)
                .map_err(|error| EngineError::internal("processor count", error))
        });
        let (sys, cpus, turns) = tokio::join!(system(runner), readings, self.store_blocking(Engine::turns_running));
        let cpus = cpus.unwrap_or_else(|error| {
            tracing::warn!(%error, "processor estimate unavailable");
            0
        });
        let agents = match turns.and_then(|n| u32::try_from(n).map_err(|error| EngineError::internal("agent count", error))) {
            Ok(number) => Some(number),
            Err(error) => {
                tracing::warn!(%error, "machine load agent count unavailable");
                None
            }
        };
        let sample = MachineLoadSample {
            at_ms,
            processes: count,
            agents,
            memory_percent: sys.memory_free_percent.and_then(|p| 100_u32.checked_sub(p)),
            processor_percent: None,
        };
        lock(&self.machine().load).push(sample, list, cpus);
        Ok(())
    }

    pub(crate) async fn read_machine_load(&self) -> Result<MachineLoad, EngineError> {
        let _line = self.machine().sample_line.lock().await;
        {
            let mut history = lock(&self.machine().load);
            let now = now_ms();
            history.prune(now);
            if !history.samples.is_empty() {
                return Ok(history.snapshot(now));
            }
        }
        let runner = self.machine_runner();
        let list = processes(&*runner).await?;
        self.record_load(&*runner, &list, now_ms()).await?;
        Ok(lock(&self.machine().load).snapshot(now_ms()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_core::limits::MAX_MESSAGE_FRAME;
    use prost::Message;

    fn point(at_ms: u64) -> MachineLoadSample {
        MachineLoadSample {
            at_ms,
            processes: 2,
            agents: Some(1),
            memory_percent: Some(42),
            processor_percent: None,
        }
    }

    fn task(pid: u32, cpu_ms: u64, age_ms: u64) -> Proc {
        Proc {
            pid,
            pgid: pid,
            tpgid: -1,
            uid: 501,
            age_ms,
            cpu_ms,
            command: "private process".to_owned(),
        }
    }

    #[test]
    fn e3693_processor_uses_the_two_observed_samples_and_cannot_join_a_gap() {
        let mut history = History::default();
        history.push(point(WINDOW), &[task(1, STEP, STEP), task(2, 0, STEP)], 2);
        history.push(point(WINDOW + 1), &[task(1, 0, STEP)], 2);
        assert_eq!(history.samples.len(), 1);
        assert_eq!(history.samples[0].processor_percent, None);
        let at = WINDOW + STEP;
        history.push(point(at), &[task(1, STEP + STEP, STEP + STEP), task(2, STEP / 2, STEP + STEP)], 2);
        assert_eq!(history.samples[1].processor_percent, Some(75));
        history.push(point(at + STEP + STEP), &[task(1, STEP * 4, STEP * 4)], 2);
        assert_eq!(history.samples[2].processor_percent, None);
        history.push(point(at + STEP * 3), &[task(1, STEP * 4, STEP * 5)], 2);
        assert_eq!(history.samples[3].processor_percent, Some(0));
        history.push(point(at + STEP * 4), &[task(1, u64::MAX, STEP * 6)], 2);
        assert_eq!(history.samples[4].processor_percent, Some(100));
        assert!(history.snapshot(at - STEP - 1).samples.is_empty());
        assert!(history.baseline.is_empty());
    }

    #[test]
    fn e3693_no_join_across_reused_missing_ambiguous_or_restarted_processes() {
        for next in [
            vec![task(1, STEP * 2, STEP / 2)],
            vec![task(1, STEP * 2, STEP * 2), task(1, STEP, STEP * 2)],
            vec![task(2, STEP * 2, STEP * 2)],
            vec![task(1, 1, STEP * 2)],
            vec![Proc {
                uid: 502,
                ..task(1, STEP * 2, STEP * 2)
            }],
        ] {
            let mut history = History::default();
            history.push(point(WINDOW), &[task(1, STEP, STEP)], 2);
            history.push(point(WINDOW + STEP), &next, 2);
            assert_eq!(history.samples[1].processor_percent, None);
        }
    }

    #[test]
    fn e3693_the_longest_history_fits_one_frame_and_expires() {
        let mut history = History::default();
        for at_ms in (u64::MAX - WINDOW..=u64::MAX).step_by(STEP as usize) {
            let sample = MachineLoadSample {
                processes: u32::MAX,
                agents: Some(u32::MAX),
                ..point(at_ms)
            };
            history.push(sample, &[task(1, at_ms, at_ms)], 1);
        }
        let report = history.snapshot(u64::MAX);
        assert_eq!(report.samples.len() as u64, WINDOW / STEP);
        assert!(report.encoded_len() < MAX_MESSAGE_FRAME);
        let mut history = History::default();
        history.push(point(STEP), &[task(1, 0, 0)], 2);
        assert!(history.snapshot(STEP + WINDOW).samples.is_empty());
        assert!(history.baseline.is_empty());
    }
}
