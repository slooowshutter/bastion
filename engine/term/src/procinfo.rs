//! The start time of a process. A process is its ID plus its start time
//! (ARCHITECTURE.md section 4.1), because the system uses an ID again.

use std::io;

/// The start time of the process `pid`, as a number that only has a meaning
/// when two of them are compared. An error when no such process exists.
#[cfg(target_os = "macos")]
#[allow(unsafe_code)]
pub fn start_time(pid: u32) -> io::Result<u64> {
    let mut info = std::mem::MaybeUninit::<libc::proc_bsdinfo>::zeroed();
    let size = std::mem::size_of::<libc::proc_bsdinfo>() as libc::c_int;
    // SAFETY: `info` is a valid buffer of `size` bytes, and the call writes at most `size` bytes.
    let written = unsafe {
        libc::proc_pidinfo(
            pid as libc::c_int,
            libc::PROC_PIDTBSDINFO,
            0,
            info.as_mut_ptr().cast(),
            size,
        )
    };
    if written != size {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: the call filled the whole struct.
    let info = unsafe { info.assume_init() };
    Ok(info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec)
}

/// The start time of the process `pid`, as a number that only has a meaning
/// when two of them are compared. An error when no such process exists.
#[cfg(target_os = "linux")]
pub fn start_time(pid: u32) -> io::Result<u64> {
    let stat = std::fs::read_to_string(format!("/proc/{pid}/stat"))?;
    // The process name can hold spaces and brackets. The fields after the last ")" are plain.
    let after_name = stat.rsplit_once(')').map(|(_, rest)| rest).unwrap_or("");
    // Field 22 of the line is the start time. It is the 20th field after the name.
    after_name
        .split_whitespace()
        .nth(19)
        .and_then(|field| field.parse().ok())
        .ok_or_else(|| {
            io::Error::new(
                io::ErrorKind::InvalidData,
                format!("no start time in /proc/{pid}/stat"),
            )
        })
}

#[cfg(test)]
mod tests {
    use super::start_time;

    #[test]
    fn own_start_time_is_stable_and_a_missing_process_fails() {
        let first = start_time(std::process::id()).expect("own process");
        assert_eq!(first, start_time(std::process::id()).expect("own process"));
        assert!(first > 0);
        // PID 0x7fff_fff0 is over the highest process ID of macOS and Linux.
        assert!(start_time(0x7fff_fff0).is_err());
    }
}
