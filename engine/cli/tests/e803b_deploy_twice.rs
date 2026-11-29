//! Card E803b, check fix: every deploy makes the programs folder anew, so a
//! copy never writes over a program that ran (killed on Apple Silicon).
#![cfg(target_os = "macos")]

use std::process::Command;

#[test]
fn e803b_programs_folder_is_new_each_deploy() {
    let script = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../deploy/deploy-host.sh");
    for _ in 0..2 {
        let out = Command::new("/bin/bash")
            .arg(&script)
            .args(["--dry-run", "build-box"])
            .output()
            .expect("bash runs");
        assert!(out.status.success());
        let text = String::from_utf8_lossy(&out.stdout).to_string();
        let steps: Vec<&str> = text.lines().filter_map(|l| l.strip_prefix("+ ")).collect();
        let at = |needle: &str| {
            steps
                .iter()
                .position(|s| s.contains(needle))
                .unwrap_or_else(|| panic!("{needle} in {text}"))
        };
        let rm = at("rm -rf ");
        assert!(steps[rm].ends_with("deploy-programs/macos-arm64"));
        assert!(rm < at("mkdir -p ") && rm < at("bastiond "));
    }
}
