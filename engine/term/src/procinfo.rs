//! The start time of a process, and its parent. A process is its ID plus
//! its start time (ARCHITECTURE.md section 4.1), because the system uses an
//! ID again.

use std::io;

/// The start time of the process `pid`, as a number that only has a meaning
/// when two of them are compared. An error when no such process exists.
#[cfg(target_os = "macos")]
pub fn start_time(pid: u32) -> io::Result<u64> {
    let info = bsd_info(pid)?;
    Ok(info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec)
}

/// The start time of the process `pid`, as a number that only has a meaning
/// when two of them are compared. An error when no such process exists.
#[cfg(target_os = "linux")]
pub fn start_time(pid: u32) -> io::Result<u64> {
    // Field 22 of the line is the start time.
    stat_field(pid, 22, "start time")
}

/// The group and the start time must come from the same observation.
/// A shell's PID can have been assigned to a different process since exit.
pub(crate) fn foreground_command(shell: crate::pty::ProcessIdentity) -> io::Result<Option<bool>> {
    if shell.pid == 0 || shell.start_time == 0 {
        return Ok(None);
    }
    #[cfg(target_os = "macos")]
    let (start, group, foreground) = {
        let info = bsd_info(shell.pid)?;
        (
            info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec,
            info.pbi_pgid,
            i64::from(info.e_tpgid),
        )
    };
    #[cfg(target_os = "linux")]
    let (start, group, foreground) = stat_groups(&std::fs::read_to_string(format!("/proc/{}/stat", shell.pid))?)?;
    Ok(observed_command(shell.start_time, start, group, foreground))
}

fn observed_command(expected: u64, start: u64, group: u32, foreground: i64) -> Option<bool> {
    (start != 0 && start == expected && group != 0 && foreground > 0 && foreground <= i64::from(i32::MAX))
        .then_some(foreground != i64::from(group))
}

#[cfg(any(target_os = "linux", test))]
fn stat_groups(stat: &str) -> io::Result<(u64, u32, i64)> {
    // Fields 22, 5 and 8 of the same /proc/<pid>/stat.
    Ok((
        stat_value(stat, 22, "start time")?,
        stat_value(stat, 5, "process group")?,
        stat_value(stat, 8, "foreground group")?,
    ))
}

/// The parent of the process `pid` (CONTRACTS-30.md 4.3). An error when no
/// such process exists.
#[cfg(target_os = "macos")]
pub fn parent_pid(pid: u32) -> io::Result<u32> {
    Ok(bsd_info(pid)?.pbi_ppid)
}

/// The parent of the process `pid` (CONTRACTS-30.md 4.3). An error when no
/// such process exists.
#[cfg(target_os = "linux")]
pub fn parent_pid(pid: u32) -> io::Result<u32> {
    // Field 4 of the line is the parent.
    stat_field(pid, 4, "parent")
}

/// What the kernel of macOS tells of the process `pid`.
#[cfg(target_os = "macos")]
#[allow(unsafe_code)]
fn bsd_info(pid: u32) -> io::Result<libc::proc_bsdinfo> {
    let mut info = std::mem::MaybeUninit::<libc::proc_bsdinfo>::zeroed();
    let size = std::mem::size_of::<libc::proc_bsdinfo>() as libc::c_int;
    // SAFETY: `info` is a valid buffer of `size` bytes, and the call writes at most `size` bytes.
    let written = unsafe { libc::proc_pidinfo(pid as libc::c_int, libc::PROC_PIDTBSDINFO, 0, info.as_mut_ptr().cast(), size) };
    if written != size {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: the call filled the whole struct.
    Ok(unsafe { info.assume_init() })
}

/// The field `number` (from 1, as `man 5 proc` counts) of `/proc/<pid>/stat`.
/// `what` names it in the error.
#[cfg(target_os = "linux")]
fn stat_field<T: std::str::FromStr>(pid: u32, number: usize, what: &str) -> io::Result<T> {
    let stat = std::fs::read_to_string(format!("/proc/{pid}/stat"))?;
    stat_value(&stat, number, what)
}

#[cfg(any(target_os = "linux", test))]
fn stat_value<T: std::str::FromStr>(stat: &str, number: usize, what: &str) -> io::Result<T> {
    // The process name can hold spaces and brackets. The fields after the last ")" are plain:
    // the first of them is field 3.
    let after_name = stat.rsplit_once(')').map(|(_, rest)| rest).unwrap_or("");
    after_name
        .split_whitespace()
        .nth(number - 3)
        .and_then(|field| field.parse().ok())
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, format!("no {what} in the process stat record")))
}

#[cfg(test)]
mod tests {
    use super::{parent_pid, start_time};

    #[test]
    fn e3008_the_parent_of_a_child_is_this_process() {
        let mut child = std::process::Command::new("sleep").arg("30").spawn().expect("a child");
        let parent = parent_pid(child.id());
        // Ended before the asserts, so that a failure leaves no process.
        let _ = child.kill();
        let _ = child.wait();
        assert_eq!(parent.expect("the parent of a child"), std::process::id());
        assert_eq!(
            parent_pid(std::process::id()).expect("own parent"),
            std::os::unix::process::parent_id()
        );
        assert!(parent_pid(0x7fff_fff0).is_err());
    }

    #[test]
    fn own_start_time_is_stable_and_a_missing_process_fails() {
        let first = start_time(std::process::id()).expect("own process");
        assert_eq!(first, start_time(std::process::id()).expect("own process"));
        assert!(first > 0);
        // PID 0x7fff_fff0 is over the highest process ID of macOS and Linux.
        assert!(start_time(0x7fff_fff0).is_err());
    }
}

#[cfg(test)]
mod activity_tests {
    use super::{observed_command, stat_groups};

    #[test]
    fn e4229_only_the_same_live_shell_and_a_known_foreground_group_give_an_answer() {
        assert_eq!(observed_command(99, 99, 7, 9), Some(true));
        assert_eq!(observed_command(99, 99, 7, 7), Some(false));
        assert_eq!(observed_command(99, 100, 7, 9), None);
        assert_eq!(observed_command(0, 0, 7, 9), None);
        assert_eq!(observed_command(99, 99, 0, 9), None);
        for unknown in [-1, 0, i64::from(u32::MAX)] {
            assert_eq!(observed_command(99, 99, 7, unknown), None);
        }
    }

    #[test]
    fn e4229_linux_reads_one_sample_even_with_parentheses_in_the_name() -> std::io::Result<()> {
        let stat = "27 (shell ) example) S 4 27 6 7 28 9 10 11 12 13 14 15 16 17 18 19 20 21 1717 23";
        assert_eq!(stat_groups(stat)?, (1717, 27, 28));
        assert!(stat_groups("27 (shell) S 4 27 6 7 28").is_err());
        Ok(())
    }
}
