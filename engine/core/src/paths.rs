//! Where the engine keeps its files. CONTRACTS.md section 9.
//!
//! ```text
//! <root>/                      host: /opt/bastion, or ~/.bastion with no sudo
//!                              local: ~/Library/Application Support/Bastion/local
//!   bin/bastiond               the fixed path of the binary (host role)
//!   state/
//!     engine.json              the state file: host ID, terminals, stored results
//!     devices.json             device IDs and the SHA-256 of their tokens
//!     cli.token                the token of the device `cli`, for the tool `bastion`
//!     bastiond.sock            the local socket
//!     bastiond.log             the engine log
//!     terminals/<terminalID>/  the byte log of one terminal: `meta` and `*.seg`
//!     bastion.db               the store of part 2 (CONTRACTS-2.md section 11 has the rest)
//!     chats/<chatID>/          the journal of one chat: `*.seg` (CONTRACTS-3.md section 2)
//!     voice.json               the ElevenLabs key and agent (CONTRACTS-10.md section 4)
//!     vault.json               the other keys of the Vault (CONTRACTS-18.md 2.1)
//!   w/<workspaceID>/           the worktree of one workspace
//! ```

use std::path::{Path, PathBuf};

/// The folders of one engine. Nothing here touches the disk.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Paths {
    root: PathBuf,
}

impl Paths {
    pub fn new(root: impl Into<PathBuf>) -> Paths {
        Paths { root: root.into() }
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    pub fn state(&self) -> PathBuf {
        self.root.join("state")
    }

    pub fn state_file(&self) -> PathBuf {
        self.state().join("engine.json")
    }

    pub fn devices_file(&self) -> PathBuf {
        self.state().join("devices.json")
    }

    pub fn cli_token(&self) -> PathBuf {
        self.state().join("cli.token")
    }

    pub fn socket(&self) -> PathBuf {
        self.state().join("bastiond.sock")
    }

    pub fn log_file(&self) -> PathBuf {
        self.state().join("bastiond.log")
    }

    pub fn terminals(&self) -> PathBuf {
        self.state().join("terminals")
    }

    pub fn terminal(&self, terminal_id: &str) -> PathBuf {
        self.terminals().join(terminal_id)
    }

    // Part 2 (CONTRACTS-2.md section 11).

    /// The store: `state/bastion.db`.
    pub fn store(&self) -> PathBuf {
        self.state().join("bastion.db")
    }

    /// The state file of part 1, after the move to the store.
    pub fn state_file_moved(&self) -> PathBuf {
        self.state().join("engine.json.moved")
    }

    /// Optional settings of this engine: `state/settings.json`.
    pub fn settings_file(&self) -> PathBuf {
        self.state().join("settings.json")
    }

    pub fn keeper_socket(&self) -> PathBuf {
        self.state().join("keeper.sock")
    }

    pub fn keeper_log(&self) -> PathBuf {
        self.state().join("keeper.log")
    }

    /// The folders of the GitHub logins: `state/gh`.
    pub fn gh(&self) -> PathBuf {
        self.state().join("gh")
    }

    /// `GH_CONFIG_DIR` of one login.
    pub fn gh_login(&self, git_login_id: &str) -> PathBuf {
        self.gh().join(git_login_id)
    }

    /// `GIT_CONFIG_GLOBAL` of one organization.
    pub fn gitconfig(&self, organization_id: &str) -> PathBuf {
        self.state().join("gitconfig").join(organization_id)
    }

    /// The worktrees: `<root>/w`.
    pub fn workspaces(&self) -> PathBuf {
        self.root.join("w")
    }

    /// The worktree of one workspace.
    pub fn workspace(&self, workspace_id: &str) -> PathBuf {
        self.workspaces().join(workspace_id)
    }

    /// Short-lived files of the engine: `state/tmp` (CONTRACTS-6.md 5.3).
    /// The one who writes a file there removes it.
    pub fn tmp(&self) -> PathBuf {
        self.state().join("tmp")
    }

    /// What the archives of the workspaces keep: `state/archive`
    /// (CONTRACTS-6.md 7.4).
    pub fn archives(&self) -> PathBuf {
        self.state().join("archive")
    }

    /// The kept files and the `.context` of one archived workspace.
    pub fn archive(&self, workspace_id: &str) -> PathBuf {
        self.archives().join(workspace_id)
    }

    // Part 3 (CONTRACTS-3.md section 13).

    /// The journals of the chats: `state/chats`.
    pub fn chats(&self) -> PathBuf {
        self.state().join("chats")
    }

    /// The journal of one chat.
    pub fn chat(&self, chat_id: &str) -> PathBuf {
        self.chats().join(chat_id)
    }

    // Part 8 (CONTRACTS-8.md 10.2).

    /// The folders of the moves: `state/moves`.
    pub fn moves(&self) -> PathBuf {
        self.state().join("moves")
    }

    /// The folder of one move, mode 0700: its package on the source, what
    /// arrived on the target. The caller checks the ID first: the path is
    /// built from nothing else.
    pub fn move_folder(&self, move_id: &str) -> PathBuf {
        self.moves().join(move_id)
    }

    /// `state/service.json`: the labels or units that an install of
    /// `bastion machine` started for this root, for `doctor` (4.3, 6.1).
    pub fn service_file(&self) -> PathBuf {
        self.state().join("service.json")
    }

    // Part 10 (CONTRACTS-10.md section 4).

    /// `state/voice.json`, mode 0600: the ElevenLabs key and agent of this
    /// engine (`set_voice_key`). No file: voice is off.
    pub fn voice_file(&self) -> PathBuf {
        self.state().join("voice.json")
    }

    /// Part 23 (CONTRACTS-23.md 1.1). `state/voice-agent.json`, mode 0600:
    /// which voice agent talks, its brain, the language of its ears and the
    /// owner's own prompt. No file: the defaults.
    pub fn voice_agent_file(&self) -> PathBuf {
        self.state().join("voice-agent.json")
    }

    /// Part 23 (CONTRACTS-23.md 1.2). `state/voice-providers.json`, mode
    /// 0600: the endpoint and key of each provider of the voice agent, and
    /// what the host found with them.
    pub fn voice_providers_file(&self) -> PathBuf {
        self.state().join("voice-providers.json")
    }

    /// Part 28 (CONTRACTS-28.md 1). `state/dictation.json`, mode 0600: the
    /// speech to text of the mic of a composer. No file: the default.
    pub fn dictation_file(&self) -> PathBuf {
        self.state().join("dictation.json")
    }

    // Part 18 (CONTRACTS-18.md 2.1).

    /// `state/vault.json`, mode 0600: the keys of the Vault but the
    /// ElevenLabs one, which stays in `voice_file`.
    pub fn vault_file(&self) -> PathBuf {
        self.state().join("vault.json")
    }

    // Part 19 (CONTRACTS-8.md section 19).

    /// `state/machine.json`: the settings of this machine that the engine
    /// writes (`set_keep_awake`). No file: the defaults.
    pub fn machine_file(&self) -> PathBuf {
        self.state().join("machine.json")
    }

    /// The folder of Chief's project: `<root>/chief` (CONTRACTS-30.md
    /// section 1). `open_chief` makes it.
    pub fn chief(&self) -> PathBuf {
        self.root.join("chief")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn p30_the_journal_of_a_chat_is_under_state_chats() {
        let paths = Paths::new("/opt/bastion");
        assert_eq!(paths.chats(), Path::new("/opt/bastion/state/chats"));
        assert_eq!(paths.chat("abc"), Path::new("/opt/bastion/state/chats/abc"));
    }

    #[test]
    fn s3001_the_folder_of_chief_is_under_the_root() {
        let paths = Paths::new("/opt/bastion");
        assert_eq!(paths.chief(), Path::new("/opt/bastion/chief"));
    }

    #[test]
    fn e1803_the_vault_file_is_beside_the_voice_file() {
        let paths = Paths::new("/opt/bastion");
        assert_eq!(paths.vault_file(), Path::new("/opt/bastion/state/vault.json"));
        assert_eq!(paths.vault_file().parent(), paths.voice_file().parent());
    }
}
