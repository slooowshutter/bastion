//! Card E3201 (CONTRACTS-32.md sections 3 to 5): the icons of a project, on
//! a real engine, registry, store and git. What `list_project_icons` finds
//! and in which order, what `read_project_icon_file` reads and refuses, what
//! `set_project_icon` keeps and refuses, the key `icon` of `bastion.json`,
//! and what a connection of protocol 1 gets.

mod common;

use std::path::Path;

use bastion_core::limits::{PROJECT_ICON_FILE_MAX_BYTES, PROJECT_ICON_MAX_BYTES, PROJECTS_ICONS_TOTAL_MAX_BYTES};
use bastion_net::version::{HostNumbers, check_command, rewrite_host_event, rewrite_result};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::FoundIconKind as Kind;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use bastion_store::ProjectRow;
use common::engine_world::EngineWorld;
use common::{git, repo};

/// create-next-app's `favicon.ico` and v0's `icon.svg`: stock files.
const NEXT_FAVICON: &[u8] = include_bytes!("../../../tests/fixtures/project-icons/next-favicon.ico");
const V0_ICON: &[u8] = include_bytes!("../../../tests/fixtures/project-icons/v0-icon.svg");

/// The header of a PNG of `width` by `height`: the engine reads no more.
fn png(width: u32, height: u32) -> Vec<u8> {
    let mut bytes = b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR".to_vec();
    bytes.extend_from_slice(&width.to_be_bytes());
    bytes.extend_from_slice(&height.to_be_bytes());
    bytes.extend_from_slice(&[8, 6, 0, 0, 0, 0x12, 0x34, 0x56, 0x78]);
    bytes
}

fn svg(width: u32, height: u32) -> Vec<u8> {
    format!(r#"<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}"><rect width="{width}" height="{height}"/></svg>"#).into_bytes()
}

fn put(main: &Path, path: &str, bytes: &[u8]) {
    let file = main.join(path);
    std::fs::create_dir_all(file.parent().expect("a folder")).expect("folder");
    std::fs::write(file, bytes).expect("write");
}

async fn list(w: &EngineWorld, project_id: &str) -> Result<pb::ProjectIconList, pb::Error> {
    let body = Body::ListProjectIcons(pb::ListProjectIcons {
        project_id: project_id.into(),
    });
    w.run(body).await.map(|outcome| match outcome {
        Outcome::ProjectIcons(list) => list,
        other => panic!("project_icons: {other:?}"),
    })
}

async fn read(w: &EngineWorld, project_id: &str, path: &str) -> Result<Vec<u8>, pb::Error> {
    let body = Body::ReadProjectIconFile(pb::ReadProjectIconFile {
        project_id: project_id.into(),
        path: path.into(),
    });
    w.run(body).await.map(|outcome| match outcome {
        Outcome::ProjectIconFile(file) => {
            assert_eq!((file.project_id.as_str(), file.path.as_str()), (project_id, path));
            file.data
        }
        other => panic!("project_icon_file: {other:?}"),
    })
}

async fn set(w: &EngineWorld, project_id: &str, pick: &str, source: &str, image: Vec<u8>, looked: bool) -> Result<pb::Project, pb::Error> {
    let body = Body::SetProjectIcon(pb::SetProjectIcon {
        project_id: project_id.into(),
        pick: pick.into(),
        source: source.into(),
        image,
        looked,
    });
    w.run(body).await.map(|outcome| match outcome {
        Outcome::Project(project) => project,
        other => panic!("project: {other:?}"),
    })
}

fn refused<T: std::fmt::Debug>(result: Result<T, pb::Error>) -> ErrorCode {
    let error = result.expect_err("refused");
    assert!(!error.message.is_empty(), "a refusal says why");
    ErrorCode::try_from(error.code).expect("a known code")
}

fn snapshot_icon(w: &EngineWorld, project_id: &str) -> pb::ProjectIcon {
    let project = w
        .registry
        .host_snapshot()
        .projects
        .into_iter()
        .find(|project| project.project_id == project_id)
        .expect("the project in the snapshot");
    project.icon.unwrap_or_default()
}

/// `(path, kind, format, width, height, stock, by_itself)` of each found icon.
type Row = (String, Kind, String, u32, u32, bool, bool);

fn rows(list: &pb::ProjectIconList) -> Vec<Row> {
    list.icons
        .iter()
        .map(|icon| {
            (
                icon.path.clone(),
                icon.kind(),
                icon.format.clone(),
                icon.width,
                icon.height,
                icon.stock,
                icon.by_itself,
            )
        })
        .collect()
}

fn row(path: &str, kind: Kind, format: &str, size: (u32, u32), stock: bool, by_itself: bool) -> Row {
    (path.into(), kind, format.into(), size.0, size.1, stock, by_itself)
}

/// A git project with an image of each kind, a stock file of each rule, a
/// file that is not what its name says, an ignored folder and a file that
/// is not committed.
async fn icons_project(w: &EngineWorld) -> pb::Project {
    let main = w.main("shop");
    repo(&main);
    put(&main, ".gitignore", b"node_modules/\n");
    put(&main, "public/favicon.svg", &svg(32, 32));
    put(&main, "apps/admin/public/favicon.svg", &svg(32, 32));
    put(&main, "public/icon.svg", V0_ICON);
    put(&main, "app/favicon.ico", NEXT_FAVICON);
    put(&main, "public/favicon-32x32.png", &png(32, 32));
    put(&main, "public/favicon-broken.png", b"not an image at all");
    put(&main, "ios/Shop/Assets.xcassets/AppIcon.appiconset/icon-1024.png", &png(1024, 1024));
    put(&main, "ios/Shop/Assets.xcassets/AppIcon.appiconset/icon-20.png", &png(20, 20));
    put(&main, "android/app/src/main/res/mipmap-hdpi/ic_launcher.png", &png(72, 72));
    put(&main, "android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png", &png(192, 192));
    put(&main, "assets/brand-logo.png", &png(512, 512));
    put(&main, "assets/logo-wide.svg", &svg(400, 100));
    put(&main, "public/placeholder-logo.png", &png(100, 100));
    put(&main, "docs/screenshot.png", &png(1280, 800));
    put(&main, "node_modules/pkg/favicon.ico", NEXT_FAVICON);
    git(&main, &["add", "."]);
    git(&main, &["commit", "-q", "-m", "icons"]);
    // Not committed yet: it counts.
    put(&main, "public/logo.svg", &svg(64, 64));
    w.open(&main).await
}

#[tokio::test(flavor = "multi_thread")]
async fn e3201_finds_each_kind_in_the_order_of_the_contract() {
    let w = EngineWorld::new("").await;
    let project = icons_project(&w).await;
    let found = list(&w, &project.project_id).await.expect("listed");
    assert_eq!(found.project_id, project.project_id);
    assert!(!found.cut);
    let svg_size = (32, 32);
    assert_eq!(
        rows(&found),
        vec![
            // Favicons: the SVGs first (they draw at any size), then by the
            // shorter path; v0's `icon.svg` is listed, and never by itself.
            row("public/icon.svg", Kind::Favicon, "svg", (180, 180), true, false),
            row("public/favicon.svg", Kind::Favicon, "svg", svg_size, false, true),
            row("apps/admin/public/favicon.svg", Kind::Favicon, "svg", svg_size, false, true),
            row("app/favicon.ico", Kind::Favicon, "ico", (256, 256), true, false),
            row("public/favicon-32x32.png", Kind::Favicon, "png", (32, 32), false, true),
            // App icons: the largest of each folder, `mipmap-*` as one.
            row(
                "ios/Shop/Assets.xcassets/AppIcon.appiconset/icon-1024.png",
                Kind::AppIcon,
                "png",
                (1024, 1024),
                false,
                true
            ),
            row(
                "android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png",
                Kind::AppIcon,
                "png",
                (192, 192),
                false,
                true
            ),
            // Logos: square or close first; a wide one last, never by itself.
            row("public/logo.svg", Kind::Logo, "svg", (64, 64), false, true),
            row("assets/brand-logo.png", Kind::Logo, "png", (512, 512), false, true),
            row("public/placeholder-logo.png", Kind::Logo, "png", (100, 100), true, false),
            row("assets/logo-wide.svg", Kind::Logo, "svg", (400, 100), false, false),
        ]
    );
    let sizes: Vec<u64> = found.icons.iter().map(|icon| icon.bytes).collect();
    assert_eq!(sizes[3], NEXT_FAVICON.len() as u64);
    // Look again: a logo added since is found.
    put(&w.main("shop"), "brand/logo-square.png", &png(300, 300));
    let again = list(&w, &project.project_id).await.expect("listed again");
    assert!(again.icons.iter().any(|icon| icon.path == "brand/logo-square.png"));
}

#[tokio::test(flavor = "multi_thread")]
async fn e3201_a_folder_project_is_walked_without_links_hidden_or_rebuildable_folders() {
    let w = EngineWorld::new("").await;
    let main = w.main("notes");
    put(&main, "favicon.png", &png(64, 64));
    put(&main, "node_modules/pkg/favicon.png", &png(64, 64));
    put(&main, "target/logo.png", &png(64, 64));
    put(&main, ".hidden/logo.png", &png(64, 64));
    put(&w.top, "outside/logo.png", &png(64, 64));
    std::os::unix::fs::symlink(w.top.join("outside/logo.png"), main.join("logo.png")).expect("a link to a file");
    std::os::unix::fs::symlink(w.top.join("outside"), main.join("art")).expect("a link to a folder");
    let project = w.open(&main).await;
    assert_eq!(project.kind(), pb::ProjectKind::Folder);
    let found = list(&w, &project.project_id).await.expect("listed");
    let paths: Vec<&str> = found.icons.iter().map(|icon| icon.path.as_str()).collect();
    assert_eq!(paths, ["favicon.png"]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e3201_reads_one_file_and_refuses_every_other_path() {
    let w = EngineWorld::new("").await;
    let project = icons_project(&w).await;
    let id = project.project_id.as_str();
    assert_eq!(read(&w, id, "app/favicon.ico").await.expect("read"), NEXT_FAVICON);
    assert_eq!(read(&w, id, "public/logo.svg").await.expect("read"), svg(64, 64));

    let main = w.main("shop");
    put(&w.top, "secret/key.png", &png(16, 16));
    std::os::unix::fs::symlink(w.top.join("secret/key.png"), main.join("public/link.png")).expect("link");
    std::os::unix::fs::symlink(w.top.join("secret"), main.join("linked")).expect("link");
    let big = vec![0u8; PROJECT_ICON_FILE_MAX_BYTES as usize + 1];
    put(&main, "public/big.png", &big);
    for bad in [
        "../shop.git/x.png",
        "/etc/hosts.png",
        "public//favicon.svg",
        "public/./favicon.svg",
        "public\\favicon.svg",
        "",
        "docs/notes.txt",
        "public/link.png",
        "linked/key.png",
        "public/big.png",
    ] {
        assert_eq!(refused(read(&w, id, bad).await), ErrorCode::InvalidArgument, "{bad:?}");
    }
    let long = format!("{}.png", "a/".repeat(600));
    assert_eq!(refused(read(&w, id, &long).await), ErrorCode::InvalidArgument);
    assert_eq!(refused(read(&w, id, "public/gone.png").await), ErrorCode::NotFound);
    assert_eq!(refused(read(&w, "no-such-project", "public/logo.svg").await), ErrorCode::NotFound);
    assert_eq!(refused(list(&w, "no-such-project").await), ErrorCode::NotFound);
}

#[tokio::test(flavor = "multi_thread")]
async fn e3201_keeps_each_pick_and_publishes_it() {
    let w = EngineWorld::new("").await;
    let project = icons_project(&w).await;
    let id = project.project_id.as_str();
    // A new project: nothing yet, so a Mac looks by itself.
    assert_eq!(snapshot_icon(&w, id), pb::ProjectIcon::default());

    // What a Mac found by itself.
    let found = set(&w, id, "", "public/favicon.svg", png(96, 96), true).await.expect("found");
    let icon = found.icon.clone().expect("an icon");
    assert_eq!(
        (icon.pick.as_str(), icon.source.as_str(), icon.image.clone()),
        ("", "public/favicon.svg", png(96, 96))
    );
    assert!(icon.looked_ms > 0);
    assert_eq!(snapshot_icon(&w, id), icon);

    // The owner's pick of a file.
    let picked = set(&w, id, "assets/brand-logo.png", "assets/brand-logo.png", png(64, 64), false)
        .await
        .expect("picked");
    let icon = picked.icon.expect("an icon");
    assert_eq!(
        (icon.pick.as_str(), icon.source.as_str()),
        ("assets/brand-logo.png", "assets/brand-logo.png")
    );
    assert_eq!(icon.image, png(64, 64));
    // A Mac that looked meanwhile does not take it back.
    assert_eq!(
        refused(set(&w, id, "", "public/favicon.svg", png(96, 96), true).await),
        ErrorCode::FailedPrecondition
    );
    assert_eq!(snapshot_icon(&w, id).pick, "assets/brand-logo.png");

    // An upload, then the letter.
    let upload = set(&w, id, "upload", "upload", png(96, 96), false)
        .await
        .expect("upload")
        .icon
        .expect("an icon");
    assert_eq!((upload.pick.as_str(), upload.source.as_str()), ("upload", "upload"));
    let letter = set(&w, id, "letter", "", Vec::new(), false)
        .await
        .expect("letter")
        .icon
        .expect("an icon");
    assert_eq!(
        (letter.pick.as_str(), letter.source.as_str(), letter.image.len()),
        ("letter", "", 0)
    );

    // Reset: by itself again, and a Mac looks again.
    let reset = set(&w, id, "", "", Vec::new(), false).await.expect("reset").icon.expect("an icon");
    assert_eq!(
        (reset.pick.as_str(), reset.source.as_str(), reset.image.len(), reset.looked_ms),
        ("", "", 0, 0)
    );
    // A Mac that found nothing.
    let none = set(&w, id, "", "", Vec::new(), true).await.expect("none").icon.expect("an icon");
    assert_eq!((none.source.as_str(), none.image.len()), ("", 0));
    assert!(none.looked_ms > 0);

    // Kept in the store, so a start of the engine has it.
    let kept = w.store.lock().expect("store").project_icon(id).expect("read");
    assert_eq!(kept.looked_ms, none.looked_ms);
}

#[tokio::test(flavor = "multi_thread")]
async fn e3201_refuses_a_wrong_mix_or_image() {
    let w = EngineWorld::new("").await;
    let project = icons_project(&w).await;
    let id = project.project_id.as_str();
    let invalid = [
        ("letter", "", png(96, 96), false),
        ("letter", "letter", Vec::new(), false),
        ("upload", "upload", Vec::new(), false),
        ("upload", "", png(96, 96), false),
        ("public/favicon.svg", "public/logo.svg", png(96, 96), false),
        ("public/favicon.svg", "public/favicon.svg", Vec::new(), false),
        ("../outside.png", "../outside.png", png(96, 96), false),
        ("public/favicon.svg", "public/favicon.svg", png(96, 96), true),
        ("", "public/favicon.svg", png(96, 96), false),
        ("", "", png(96, 96), false),
        ("", "public/favicon.svg", Vec::new(), true),
        ("", "", png(96, 96), true),
        // Not a PNG, not square, too large a side, too small, too heavy.
        ("upload", "upload", b"GIF89a".to_vec(), false),
        ("upload", "upload", png(96, 64), false),
        ("upload", "upload", png(97, 97), false),
        ("upload", "upload", png(15, 15), false),
        ("upload", "upload", [png(96, 96), vec![0; PROJECT_ICON_MAX_BYTES]].concat(), false),
    ];
    for (pick, source, image, looked) in invalid {
        let what = format!("{pick:?} {source:?} {} bytes {looked}", image.len());
        assert_eq!(
            refused(set(&w, id, pick, source, image, looked).await),
            ErrorCode::InvalidArgument,
            "{what}"
        );
    }
    assert_eq!(
        refused(set(&w, "no-such-project", "letter", "", Vec::new(), false).await),
        ErrorCode::NotFound
    );
    assert_eq!(snapshot_icon(&w, id), pb::ProjectIcon::default(), "nothing kept");
}

#[tokio::test(flavor = "multi_thread")]
async fn e3201_the_images_of_a_host_stay_below_their_total() {
    let w = EngineWorld::new("").await;
    let project = icons_project(&w).await;
    let id = project.project_id.as_str();
    let heavy = [png(96, 96), vec![0; PROJECT_ICON_MAX_BYTES - png(96, 96).len()]].concat();
    assert_eq!(heavy.len(), PROJECT_ICON_MAX_BYTES);
    {
        let store = w.store.lock().expect("store");
        for n in 0..PROJECTS_ICONS_TOTAL_MAX_BYTES / PROJECT_ICON_MAX_BYTES {
            let other = format!("other-{n}");
            store
                .insert_project(&ProjectRow {
                    project_id: other.clone(),
                    name: other.clone(),
                    organization_id: project.organization_id.clone(),
                    kind: pb::ProjectKind::Folder,
                    origin_url: String::new(),
                    main_path: format!("/nowhere/{other}"),
                    settings: pb::ProjectSettings::default(),
                    branch_prefix: String::new(),
                    created_ms: 1,
                    chief: false,
                })
                .expect("a project");
            let icon = pb::ProjectIcon {
                pick: "upload".into(),
                source: "upload".into(),
                image: heavy.clone(),
                ..Default::default()
            };
            store.set_project_icon(&other, &icon).expect("an icon");
        }
    }
    assert_eq!(
        refused(set(&w, id, "upload", "upload", png(96, 96), false).await),
        ErrorCode::LimitExceeded
    );
    // The letter has no image: always kept.
    set(&w, id, "letter", "", Vec::new(), false).await.expect("the letter");
}

#[tokio::test(flavor = "multi_thread")]
async fn e3201_a_pick_of_a_file_goes_into_the_project_file_only_when_it_exists() {
    let w = EngineWorld::new("").await;
    let with_file = w.project("withfile", "{\n  \"version\": 1,\n  \"baseBranch\": \"main\"\n}\n").await;
    put(&w.main("withfile"), "public/favicon.png", &png(64, 64));
    let picked = set(
        &w,
        &with_file.project_id,
        "public/favicon.png",
        "public/favicon.png",
        png(64, 64),
        false,
    )
    .await
    .expect("picked");
    let text = std::fs::read_to_string(w.main("withfile").join("bastion.json")).expect("the file");
    let json: serde_json::Value = serde_json::from_str(&text).expect("json");
    assert_eq!(json["icon"], "public/favicon.png");
    assert_eq!(json["baseBranch"], "main", "the other keys stay");
    assert_eq!(picked.icon.expect("an icon").file_pick, "public/favicon.png");
    // Another pick leaves the file as it is.
    set(&w, &with_file.project_id, "letter", "", Vec::new(), false)
        .await
        .expect("letter");
    assert_eq!(
        std::fs::read_to_string(w.main("withfile").join("bastion.json")).expect("the file"),
        text
    );

    let without = w.project("nofile", "").await;
    put(&w.main("nofile"), "public/favicon.png", &png(64, 64));
    set(
        &w,
        &without.project_id,
        "public/favicon.png",
        "public/favicon.png",
        png(64, 64),
        false,
    )
    .await
    .expect("picked");
    assert!(!w.main("nofile").join("bastion.json").exists(), "never made for an icon");

    // A path in the file that breaks the rule is not taken.
    let bad = w.project("badpick", "{\n  \"version\": 1,\n  \"icon\": \"../x.png\"\n}\n").await;
    assert_eq!(snapshot_icon(&w, &bad.project_id).file_pick, "");
    let good = w
        .project("goodpick", "{\n  \"version\": 1,\n  \"icon\": \"brand/mark.svg\"\n}\n")
        .await;
    assert_eq!(snapshot_icon(&w, &good.project_id).file_pick, "brand/mark.svg");
}

#[tokio::test(flavor = "multi_thread")]
async fn e3201_protocol_1_gets_no_icon_and_no_icon_command() {
    let w = EngineWorld::new("").await;
    let project = icons_project(&w).await;
    let set_body = pb::SetProjectIcon {
        project_id: project.project_id.clone(),
        pick: "upload".into(),
        source: "upload".into(),
        image: png(96, 96),
        looked: false,
    };
    let picked = set(&w, &project.project_id, "upload", "upload", png(96, 96), false)
        .await
        .expect("picked");
    assert!(picked.icon.is_some());

    let mut snapshot = w.registry.host_snapshot();
    HostNumbers::start(1, 0, &mut snapshot);
    assert!(snapshot.projects.iter().all(|project| project.icon.is_none()));
    let mut event = Event::ProjectUpserted(picked.clone());
    rewrite_host_event(1, &mut event);
    assert!(matches!(event, Event::ProjectUpserted(ref project) if project.icon.is_none()));
    let mut result = pb::CommandResult {
        command_id: "c".into(),
        result: Some(Outcome::Project(picked)),
    };
    rewrite_result(1, &mut result);
    assert!(matches!(result.result, Some(Outcome::Project(ref project)) if project.icon.is_none()));
    for body in [
        Body::SetProjectIcon(set_body),
        Body::ListProjectIcons(pb::ListProjectIcons {
            project_id: project.project_id.clone(),
        }),
        Body::ReadProjectIconFile(pb::ReadProjectIconFile {
            project_id: project.project_id.clone(),
            path: "public/logo.svg".into(),
        }),
    ] {
        let command = pb::Command {
            command_id: "c".into(),
            body: Some(body),
        };
        assert!(check_command(1, &command).is_err());
        assert!(check_command(2, &command).is_ok());
    }
}
