//! Acceptance tests of card E16: projects and used names. CONTRACTS-2.md section 2.

use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_store::{ProjectRow, Store, StoreError};

fn store() -> Store {
    Store::open_in_memory(1_000).expect("open")
}

fn project(store: &Store, name: &str, created_ms: u64) -> ProjectRow {
    ProjectRow {
        project_id: new_id(),
        name: name.into(),
        organization_id: store.first_organization_id().expect("the first organization"),
        kind: pb::ProjectKind::Git,
        origin_url: format!("https://github.com/acme/{name}.git"),
        main_path: format!("/Users/someone/Code/{name}"),
        settings: pb::ProjectSettings {
            base_branch: "main".into(),
            copy_list: vec![".env*".into(), "config/local.json".into()],
            shared_folders: vec!["data".into()],
            setup_command: "npm install && echo \"it's done\"".into(),
            rebuildable: vec![],
        },
        branch_prefix: "marc/".into(),
        created_ms,
        chief: false,
    }
}

#[test]
fn e16_a_project_round_trips_with_every_field() {
    let store = store();
    let alpha = project(&store, "alpha", 3_000);
    let beta = ProjectRow {
        kind: pb::ProjectKind::Folder,
        origin_url: String::new(),
        settings: pb::ProjectSettings::default(),
        branch_prefix: String::new(),
        ..project(&store, "beta", 2_000)
    };
    store.insert_project(&alpha).expect("alpha");
    store.insert_project(&beta).expect("beta");
    assert_eq!(store.projects().expect("list"), [beta.clone(), alpha.clone()]);
    assert_eq!(store.project(&alpha.project_id).expect("one"), Some(alpha.clone()));
    assert_eq!(store.project(&new_id()).expect("none"), None);
    assert_eq!(store.project_by_main_path(&alpha.main_path).expect("by path"), Some(alpha.clone()));
    assert_eq!(store.project_by_main_path("/Users/someone/Code").expect("a folder above"), None);
    assert_eq!(store.project_by_origin(&alpha.origin_url).expect("by origin"), Some(alpha));
    assert_eq!(store.project_by_origin("").expect("an empty origin finds nothing"), None);
}

#[test]
fn e16_the_name_and_the_main_folder_are_unique() {
    let store = store();
    let alpha = project(&store, "alpha", 2_000);
    store.insert_project(&alpha).expect("alpha");
    let same_name = ProjectRow {
        name: "ALPHA".into(),
        ..project(&store, "other", 3_000)
    };
    assert!(matches!(store.insert_project(&same_name), Err(StoreError::Exists(_))));
    let same_folder = ProjectRow {
        main_path: alpha.main_path.clone(),
        ..project(&store, "other", 3_000)
    };
    assert!(matches!(store.insert_project(&same_folder), Err(StoreError::Exists(_))));
    let no_organization = ProjectRow {
        organization_id: new_id(),
        ..project(&store, "other", 3_000)
    };
    assert!(matches!(store.insert_project(&no_organization), Err(StoreError::NotFound(_))));
    assert_eq!(store.projects().expect("list").len(), 1);
}

#[test]
fn e16_an_update_changes_what_it_may_and_nothing_else() {
    let store = store();
    let alpha = project(&store, "alpha", 2_000);
    let beta = project(&store, "beta", 3_000);
    store.insert_project(&alpha).expect("alpha");
    store.insert_project(&beta).expect("beta");

    let mut changed = alpha.clone();
    changed.name = "alpha two".into();
    changed.origin_url = "git@github.com:acme/alpha.git".into();
    changed.settings.base_branch = "develop".into();
    changed.settings.copy_list = vec![];
    changed.settings.rebuildable = vec!["dist".into()];
    changed.branch_prefix.clear();
    // These three never change.
    let asked = ProjectRow {
        kind: pb::ProjectKind::Folder,
        main_path: "/elsewhere".into(),
        created_ms: 77,
        ..changed.clone()
    };
    store.update_project(&asked).expect("update");
    assert_eq!(store.project(&alpha.project_id).expect("read"), Some(changed));

    let clash = ProjectRow {
        name: "Beta".into(),
        ..alpha.clone()
    };
    assert!(matches!(store.update_project(&clash), Err(StoreError::Exists(_))));
    assert!(matches!(
        store.update_project(&project(&store, "ghost", 1)),
        Err(StoreError::NotFound(_))
    ));
}

#[test]
fn e16_used_names_stay_and_a_project_with_no_workspace_can_go() {
    let store = store();
    let alpha = project(&store, "alpha", 2_000);
    let beta = project(&store, "beta", 3_000);
    store.insert_project(&alpha).expect("alpha");
    store.insert_project(&beta).expect("beta");
    assert!(!store.name_used(&alpha.project_id, "caracas").expect("read"));
    store.use_name(&alpha.project_id, "caracas").expect("use");
    store.use_name(&alpha.project_id, "caracas").expect("use again");
    assert!(store.name_used(&alpha.project_id, "caracas").expect("read"));
    assert!(!store.name_used(&alpha.project_id, "Caracas").expect("names are exact"));
    assert!(!store.name_used(&beta.project_id, "caracas").expect("another project"));

    store.remove_project(&alpha.project_id).expect("remove");
    assert_eq!(store.project(&alpha.project_id).expect("read"), None);
    assert!(matches!(store.remove_project(&alpha.project_id), Err(StoreError::NotFound(_))));
    // The names went with the project: the same ID could never come back, but the table must not keep rows of nothing.
    store.insert_project(&alpha).expect("the same row again");
    assert!(!store.name_used(&alpha.project_id, "caracas").expect("read"));
}
