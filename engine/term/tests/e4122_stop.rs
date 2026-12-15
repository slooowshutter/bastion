mod common;

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::task::{Context, Wake, Waker};

use bastion_term::session::State;
use tokio::sync::watch;

// Observe the exact instant the reply becomes available, even when the
// runtime would otherwise resume the waiting caller after Core::close.
struct StopObserver {
    closed: watch::Receiver<bool>,
    closed_at_wake: AtomicBool,
}

impl Wake for StopObserver {
    fn wake(self: Arc<Self>) {
        self.closed_at_wake.store(*self.closed.borrow(), Ordering::SeqCst);
    }
}

#[tokio::test]
async fn e4122_stop_notifies_callers_only_after_closure() -> Result<(), std::io::Error> {
    let dir = tempfile::tempdir()?;
    let session = common::start("printf ready; exit 0", dir.path()).await;
    common::wait_for(&session, "ready").await;
    common::wait_exited(&session).await;
    let observer = Arc::new(StopObserver {
        closed: session.closed(),
        closed_at_wake: AtomicBool::new(false),
    });
    let wake = Waker::from(observer.clone());
    let mut first = std::pin::pin!(session.stop());
    assert!(first.as_mut().poll(&mut Context::from_waker(&wake)).is_pending());
    let second = session.stop().await;
    assert_eq!(first.await, second);
    assert!(observer.closed_at_wake.load(Ordering::SeqCst));
    assert!(*session.closed().borrow());
    assert_eq!(session.status().borrow().state, State::Exited);
    assert_eq!(session.stop().await, second);
    assert_eq!(common::log_from(&session, 0), b"ready");
    Ok(())
}
