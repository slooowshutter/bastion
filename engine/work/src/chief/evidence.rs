//! Evidence keeps its own scope. An observed process result says nothing about
//! the number of tests run, and an owner's acceptance is a separate fact.
use bastion_core::EngineError;
use bastion_protocol::pb;

use crate::engine::Engine;

pub(super) fn observation(source: &str, summary: &str, observed_ms: u64, scope: &str) -> pb::ChiefEvidence {
    pb::ChiefEvidence {
        source: source.into(),
        summary: summary.into(),
        observed_ms,
        scope: scope.into(),
        freshness: "Recorded".into(),
        ..Default::default()
    }
}

fn total(values: impl Iterator<Item = Option<u64>>) -> Option<u64> {
    let mut values = values.peekable();
    values.peek()?;
    values.try_fold(0u64, |sum, value| sum.checked_add(value?))
}

pub(super) fn enrich(engine: &Engine, entry: &mut pb::ChiefWorkEntry) -> Result<(), EngineError> {
    let Some(attempt) = entry.attempt.as_mut() else { return Ok(()) };
    attempt.has_resolution = false;
    if let Some(reason) = engine.chief_worker_warning(&attempt.prompt_id) {
        attempt.diagnostic = reason;
    }
    if attempt.ended_ms > 0 {
        let status = match attempt.outcome() {
            pb::WorkerOutcome::Completed => "Worker reported completion and the turn ended normally",
            pb::WorkerOutcome::Interrupted => "Worker turn interrupted",
            pb::WorkerOutcome::Failed => "Assignment failed",
            pb::WorkerOutcome::Blocked => "Worker reported a blocker",
            pb::WorkerOutcome::Partial => "Worker reported partial work",
            pb::WorkerOutcome::Unconfirmed => "No confirmed completion",
            pb::WorkerOutcome::Unspecified => "Outcome pending",
        };
        entry.evidence.push(observation("Bastion", status, attempt.ended_ms, "Attempt"));
    }
    let ids: std::collections::HashSet<_> = std::iter::once(&*attempt)
        .chain(&entry.previous)
        .filter(|a| !a.turn_id.is_empty())
        .map(|a| a.turn_id.as_str())
        .collect();
    if !ids.is_empty() {
        let usage = engine.store(|s| {
            ids.iter()
                .map(|id| s.chief_turn_usage(&entry.workspace_id, &entry.chat_id, id))
                .collect::<bastion_store::Result<Vec<_>>>()
        })?;
        entry.input_tokens = total(usage.iter().map(|row| row.0));
        entry.output_tokens = total(usage.iter().map(|row| row.1));
    }
    Ok(())
}

pub(super) async fn local_check(engine: &Engine, entry: &pb::ChiefWorkEntry) -> Option<pb::ChiefEvidence> {
    let attempt = entry.attempt.as_ref()?;
    if attempt.workspace_created_ms == 0 || entry.workspace_id.is_empty() {
        return None;
    }
    match engine.chief_check(&entry.workspace_id, attempt.workspace_created_ms).await {
        Ok(observation) => observation,
        Err(error) => {
            tracing::warn!(code=?error.code,"Chief could not recheck workspace evidence");
            Some(pb::ChiefEvidence {
                freshness: "Unknown".into(),
                ..observation("Mac Check", "Revision could not be verified", 0, "Workspace")
            })
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn e4805_partial_usage_and_overflow_are_unknown() {
        assert_eq!(total([].into_iter()), None);
        assert_eq!(total([Some(8), None].into_iter()), None);
        assert_eq!(total([Some(u64::MAX), Some(1)].into_iter()), None);
        assert_eq!(total([Some(8), Some(0)].into_iter()), Some(8));
    }
}
