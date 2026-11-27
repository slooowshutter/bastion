//! Fix wave "work", item 2: `move_out_prepare` refuses a package above
//! `MOVE_PACKAGE_MAX_BYTES` before anything is stopped (CONTRACTS-8.md 7.3).

mod common;

use common::archive_world::{checkpoint_refs, work};
use common::engine_world::EngineWorld;
use common::move_world::{move_rows, prepare, refused};
use pitwall_core::limits::MOVE_PACKAGE_MAX_BYTES;
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb::{ErrorCode, WorkspaceState};

/// A workspace whose untracked file alone passes the limit: a sparse file,
/// so no byte is on the disk. The refusal comes before step 1: the
/// workspace stays `READY`, with no move row, no intent and no checkpoint.
#[tokio::test(flavor = "multi_thread")]
async fn fix_work_a_package_above_the_limit_is_refused_before_anything_stops() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let id = work.id();
    let huge = work.folder.join("huge.bin");
    std::fs::File::create(&huge)
        .expect("create")
        .set_len(MOVE_PACKAGE_MAX_BYTES + 1)
        .expect("a sparse file");
    let refs_before = checkpoint_refs(&work.main, id);

    let error = refused("move_out_prepare", prepare(&w, id, &new_id(), &[], false).await);

    assert_eq!(error.code, ErrorCode::LimitExceeded as i32, "{error:?}");
    assert_eq!(
        error.message,
        format!("the package is larger than {} GB", MOVE_PACKAGE_MAX_BYTES >> 30)
    );
    let stored = w.stored_workspace(id);
    assert_eq!(stored.state, WorkspaceState::Ready as i32, "{stored:?}");
    assert_eq!((stored.step, &stored.error, stored.move_id.as_str()), (0, &None, ""), "{stored:?}");
    assert!(move_rows(&w).is_empty(), "{:?}", move_rows(&w));
    let intents = w.store.lock().expect("lock").open_intents().expect("read");
    assert!(intents.is_empty(), "{intents:?}");
    assert_eq!(checkpoint_refs(&work.main, id), refs_before, "no checkpoint was made");
    w.registry.shutdown().await;
}
