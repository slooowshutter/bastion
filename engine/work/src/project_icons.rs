//! Card E3201. The icons of a project (CONTRACTS-32.md sections 3 to 5): the
//! image files found in its main folder, one of them read, and the pick that
//! the host keeps. The engine reads headers only: it decodes no image, runs
//! no code of the project and makes no request to the internet.

use bastion_core::EngineError;
use bastion_protocol::not_built;
use bastion_protocol::pb;

use crate::engine::Engine;

impl Engine {
    /// `list_project_icons` (section 3): the image files of the project now,
    /// in the engine's order, at most `PROJECT_ICONS_MAX`, with `cut` when
    /// more were found. The files come from `git ls-files -z --cached
    /// --others --exclude-standard` (kind `GIT`, with the project's
    /// environment) or from a walk that follows no link and skips `.git`,
    /// hidden folders and `REBUILD_FOLDERS`, up to `PROJECT_ICON_WALK_MAX`
    /// files (kind `FOLDER`). A file above `PROJECT_ICON_FILE_MAX_BYTES`, or
    /// whose bytes are not its format, is skipped with a log line that names
    /// it and says why. `NOT_FOUND` for no such project;
    /// `FAILED_PRECONDITION` with the cause when the main folder is gone or
    /// `git ls-files` fails. Disk work runs off the async threads.
    pub(crate) async fn list_project_icons(&self, list: pb::ListProjectIcons) -> Result<pb::ProjectIconList, EngineError> {
        let _ = list;
        not_built("E3201")
    }

    /// `read_project_icon_file` (section 4): the bytes of one image file of
    /// the project, as on disk. `INVALID_ARGUMENT` for a path that breaks the
    /// rule of section 4, a link on the way, or a file above
    /// `PROJECT_ICON_FILE_MAX_BYTES`; `NOT_FOUND` for no such project or
    /// file.
    pub(crate) async fn read_project_icon_file(&self, read: pb::ReadProjectIconFile) -> Result<pb::ProjectIconFile, EngineError> {
        let _ = read;
        not_built("E3201")
    }

    /// `set_project_icon` (section 5): checks the mix of `pick`, `source`,
    /// `image` and `looked` and the image, keeps the icon in the store,
    /// writes `"icon"` into `bastion.json` for a pick of a path when that
    /// file exists and can be read, and publishes the project
    /// (`project_upserted`) before it answers with it. `INVALID_ARGUMENT`
    /// for a wrong mix or image; `FAILED_PRECONDITION` for what a Mac found
    /// by itself after the owner picked; `LIMIT_EXCEEDED` when the images
    /// of the host would pass `PROJECTS_ICONS_TOTAL_MAX_BYTES`; `NOT_FOUND`
    /// for no such project.
    pub(crate) async fn set_project_icon(&self, set: pb::SetProjectIcon) -> Result<pb::Project, EngineError> {
        let _ = set;
        not_built("E3201")
    }
}
