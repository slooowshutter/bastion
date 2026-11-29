//! The bookmark folders (CONTRACTS-18.md 4.4), in the background after a
//! sync that brought a post. The links of one folder are written when its
//! read ends: a read that stops early writes none, and the next pass reads
//! that folder again, so a stop never leaves a link above a gap.

use std::collections::HashSet;

use bastion_core::EngineError;
use bastion_core::limits::X_FIRST_PAGE;
use tokio::time::Instant;

use super::api::{self, Failure};
use crate::engine::Engine;

impl Engine {
    /// Reads the folders, then the posts of each (4.4), within the wait of a
    /// sync. Not signed in: nothing.
    pub(super) async fn sync_x_folders(&self) -> Result<(), EngineError> {
        if !self.x_file().await?.is_some_and(|file| file.signed_in()) {
            return Ok(());
        }
        let setup = self.x_setup();
        let deadline = Instant::now() + setup.sync_wait;
        let setup = &setup;
        let mut folders = Vec::new();
        let (mut token, mut used) = (None::<String>, HashSet::new());
        loop {
            let at = token.as_deref();
            let read = self
                .x_read(setup, deadline, |user_id, access_token| async move {
                    api::folders(setup, &user_id, &access_token, at).await
                })
                .await;
            let page = match read {
                Ok(page) => page,
                Err(stop) => {
                    self.x_folders_stopped(stop).await;
                    return Ok(());
                }
            };
            for folder in page["data"].as_array().into_iter().flatten() {
                if let (Some(folder_id), Some(name)) = (folder["id"].as_str(), folder["name"].as_str()) {
                    folders.push((folder_id.to_string(), name.to_string()));
                }
            }
            token = api::next_place(&page, &mut used);
            if token.is_none() {
                break;
            }
        }
        self.store(|s| s.set_x_folders(&folders))?;
        for (folder_id, _) in &folders {
            // The first read of a folder takes every page; a later one a post at a time.
            let first = !self.store(|s| s.x_folder_has_links(folder_id))?;
            let max_results = if first { X_FIRST_PAGE } else { 1 };
            let (mut post_ids, mut token, mut used) = (Vec::new(), None::<String>, HashSet::new());
            'read: loop {
                let at = token.as_deref();
                let read = self
                    .x_read(setup, deadline, |user_id, access_token| async move {
                        api::folder_posts(setup, &user_id, &access_token, folder_id, max_results, at).await
                    })
                    .await;
                let page = match read {
                    Ok(page) => page,
                    Err(stop) => {
                        self.x_folders_stopped(stop).await;
                        return Ok(());
                    }
                };
                for post_id in page["data"].as_array().into_iter().flatten().filter_map(|post| post["id"].as_str()) {
                    if !first && self.store(|s| s.x_folder_has_post(folder_id, post_id))? {
                        break 'read;
                    }
                    post_ids.push(post_id.to_string());
                }
                token = api::next_place(&page, &mut used);
                if token.is_none() {
                    break;
                }
            }
            self.store(|s| s.link_x_posts(folder_id, &post_ids))?;
        }
        Ok(())
    }

    /// A read of the folders that stopped (4.1 point 3): the log says why;
    /// a 401 also signs out.
    async fn x_folders_stopped(&self, stop: Option<Failure>) {
        match stop {
            Some(failure) => {
                let problem = self.x_stop(failure).await;
                tracing::warn!(%problem, "the read of the bookmark folders of X stopped");
            }
            None => tracing::warn!("the read of the bookmark folders of X stopped at the wait of a sync"),
        }
    }
}
