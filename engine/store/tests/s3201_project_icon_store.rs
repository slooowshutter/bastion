//! Card S3201 (CONTRACTS-32.md section 11): the table `project_icon`. A
//! project with no row has an empty icon; a row is replaced whole; the sum
//! leaves out the project asked about; the row goes with its project; a
//! store from before part 32 gains the table, empty.

use bastion_protocol::pb;
use bastion_store::{ProjectRow, SCHEMA_VERSION, Store, StoreError};

fn project(store: &Store, id: &str) {
    let organization = store.first_organization().expect("the first organization");
    store
        .insert_project(&ProjectRow {
            project_id: id.into(),
            name: id.into(),
            organization_id: organization.organization_id,
            kind: pb::ProjectKind::Folder,
            origin_url: String::new(),
            main_path: format!("/code/{id}"),
            settings: pb::ProjectSettings::default(),
            branch_prefix: String::new(),
            created_ms: 1,
            chief: false,
        })
        .expect("a project");
}

fn icon(pick: &str, source: &str, image: &[u8], looked_ms: u64) -> pb::ProjectIcon {
    pb::ProjectIcon {
        pick: pick.into(),
        source: source.into(),
        image: image.to_vec(),
        looked_ms,
        file_pick: String::new(),
    }
}

#[test]
fn s3201_an_icon_is_kept_replaced_summed_and_removed_with_its_project() {
    let dir = tempfile::tempdir().expect("temp dir");
    let store = Store::open(&dir.path().join("bastion.db"), 1_000).expect("open");
    project(&store, "a");
    project(&store, "b");

    assert_eq!(store.project_icon("a").expect("read"), pb::ProjectIcon::default());
    assert_eq!(store.project_icons_bytes_except("a").expect("sum"), 0);

    let found = icon("", "public/favicon.svg", &[1; 300], 7);
    store.set_project_icon("a", &found).expect("set");
    assert_eq!(store.project_icon("a").expect("read"), found);
    let picked = icon("upload", "upload", &[2; 500], 7);
    store.set_project_icon("a", &picked).expect("replace");
    assert_eq!(store.project_icon("a").expect("read"), picked);
    store.set_project_icon("b", &icon("letter", "", &[], 0)).expect("set b");

    assert_eq!(store.project_icons_bytes_except("b").expect("sum"), 500);
    assert_eq!(store.project_icons_bytes_except("a").expect("sum"), 0);
    assert_eq!(store.project_icons_bytes_except("nobody").expect("sum"), 500);

    assert!(matches!(store.set_project_icon("nobody", &picked), Err(StoreError::NotFound(_))));

    store.remove_project("a").expect("remove");
    assert_eq!(store.project_icon("a").expect("read"), pb::ProjectIcon::default());
    assert_eq!(store.project_icons_bytes_except("nobody").expect("sum"), 0);
    // A project of the same ID later starts with no icon.
    project(&store, "a");
    assert_eq!(store.project_icon("a").expect("read"), pb::ProjectIcon::default());
}

#[test]
fn s3201_the_icon_survives_a_new_open_of_the_store() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    let kept = icon("assets/logo.svg", "assets/logo.svg", &[9; 64], 0);
    {
        let store = Store::open(&path, 1_000).expect("open");
        assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
        project(&store, "a");
        store.set_project_icon("a", &kept).expect("set");
    }
    let store = Store::open(&path, 2_000).expect("open again");
    assert_eq!(store.project_icon("a").expect("read"), kept);
}
