//! Card E1204. The level of the engine's log, changed while the engine runs
//! (CONTRACTS-12.md 10.2). `bastiond` installs the setter once, with the
//! reload handle of its log filter; the engine calls `set`. A process with
//! no setter (a test, the tool `bastion`) changes nothing.

use std::sync::OnceLock;

use crate::EngineError;

/// Applies one level ("error" to "trace") to the filter of the log.
pub type Setter = Box<dyn Fn(&str) -> Result<(), EngineError> + Send + Sync>;

static SETTER: OnceLock<Setter> = OnceLock::new();

/// Installs the setter of this process. There is one log per process, so a
/// second setter is refused.
pub fn install(setter: Setter) -> Result<(), EngineError> {
    SETTER
        .set(setter)
        .map_err(|_| EngineError::internal("the log level", "its setter is installed already"))
}

/// Applies `level`, which the caller checked. `Ok` with no setter installed.
pub fn set(level: &str) -> Result<(), EngineError> {
    match SETTER.get() {
        Some(setter) => setter(level),
        None => Ok(()),
    }
}

/// True when this process has a setter: its log has a filter that `set`
/// changes, so the level in force is that filter's, not only the one kept.
pub fn installed() -> bool {
    SETTER.get().is_some()
}
