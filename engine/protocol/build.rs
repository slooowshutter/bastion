//! Makes the Rust types from `proto/bastion/v1/bastion.proto`. Needs `protoc` on PATH.

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let proto = "../../proto/bastion/v1/bastion.proto";
    println!("cargo:rerun-if-changed={proto}");
    let out = std::path::PathBuf::from(std::env::var("OUT_DIR")?);
    // These messages carry secrets. Their Debug implementations in lib.rs
    // also hide the unvalidated endpoint of SetVoiceProvider (CONTRACTS-23.md 1.2).
    prost_build::Config::new()
        .skip_debug([
            "bastion.v1.SetMcpSecret",
            "bastion.v1.McpHeaderKey",
            "bastion.v1.McpHeaderValue",
            "bastion.v1.McpHeaderTarget",
            "bastion.v1.RunWorkspaceCommand",
            "bastion.v1.CheckWorkspaceCommand",
            "bastion.v1.AnswerCurrentTest",
            "bastion.v1.AnswerCurrentChiefItem",
            "bastion.v1.ChiefRequest",
            "bastion.v1.ChiefWork",
            "bastion.v1.ChangeChiefRequest",
            "bastion.v1.ResolveWorkerAttempt",
            "bastion.v1.ChangeReportedPlan",
            "bastion.v1.WorkerReport",
            "bastion.v1.WorkerAttempt",
            "bastion.v1.CheckAgentServerCopy",
            "bastion.v1.AgentServerCopy",
            "bastion.v1.ProjectPrompt",
            "bastion.v1.SetProjectPrompt",
            "bastion.v1.SetVaultKey",
            "bastion.v1.ChangeVaultPool",
            "bastion.v1.CheckedVaultEdit",
            "bastion.v1.ReviewedVaultEdit",
            "bastion.v1.VaultPool",
            "bastion.v1.SetVoiceKey",
            "bastion.v1.SetVoiceProvider",
            "bastion.v1.FinishXLogin",
        ])
        .file_descriptor_set_path(out.join("bastion.desc"))
        .compile_protos(&[proto], &["../../proto"])?;
    Ok(())
}
