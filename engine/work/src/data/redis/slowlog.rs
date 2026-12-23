//! The server-wide timing log is a separate explicit read from server facts.

use bastion_core::EngineError;
use bastion_core::limits::DATA_QUERY_TIMEOUT;
use bastion_protocol::pb;
use tokio::time::timeout;

use super::{Engine, bounded, open, problem, wire};

impl Engine {
    pub(crate) async fn read_redis_slow_log(&self, target: pb::RedisTarget) -> Result<pb::RedisSlowLog, EngineError> {
        let source = self.redis_source(&target).await?;
        let entries = timeout(DATA_QUERY_TIMEOUT, async {
            let mut client = open(&source).await?;
            wire::slowlog::entries(&mut client).await
        })
        .await
        .map_err(|_| problem("The Redis slow log read timed out."))??;
        self.redis_source(&target).await?;
        bounded(pb::RedisSlowLog {
            target: Some(target),
            entries,
        })
    }
}

#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../../../tests/common/mod.rs"]
mod common;

#[cfg(test)]
mod tests {
    use super::common::engine_world::EngineWorld;
    use super::*;
    use bastion_protocol::pb::{ErrorCode, command::Body};

    #[test]
    fn e4667_retired_discovery_cannot_start_a_server_read() -> Result<(), Box<dyn std::error::Error>> {
        let rt = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let world = rt.block_on(EngineWorld::new("exit 1"));
        let project = rt.block_on(world.project("timings", ""));
        let space = rt.block_on(world.workspace(&project.project_id));
        let path = world.folder(&space.workspace_id).join(".env");
        std::fs::write(&path, "REDIS_URL=redis://localhost/0\n")?;
        let request = pb::ListRedisSources {
            workspace_id: space.workspace_id.clone(),
            workspace_created_ms: space.created_ms,
        };
        let found = rt.block_on(world.engine.list_redis_sources(request.clone()))?;
        let [source] = found.sources.as_slice() else {
            return Err("expected the fixture source".into());
        };
        let target = pb::RedisTarget {
            workspace_id: space.workspace_id,
            workspace_created_ms: space.created_ms,
            source_id: source.source_id.clone(),
        };
        std::fs::remove_file(path)?;
        let updated = rt.block_on(world.engine.list_redis_sources(request))?;
        assert!(updated.sources.is_empty());
        let result = rt.block_on(world.run(Body::ReadRedisSlowLog(target)));
        assert!(matches!(result, Err(error) if error.code == ErrorCode::FailedPrecondition as i32));
        Ok(())
    }
}
