//! Card E806a. The table `move` (CONTRACTS-8.md 10.1): one move of one
//! workspace, on one side. Migration `0006_part8.sql` makes it.
//!
//! The source writes its row at step 1 of `move_out_prepare` (7.3), the
//! target at step 5 of `move_in_begin` (7.7). A row is `open` until the move
//! is `finished` or `cancelled`, and stays after that: a finished row of the
//! source keeps the manifest that "Remove the old copy" compares with (7.12),
//! and a target answers the `state` of a `move_id` that it knows (7.7 step 1).
//! The unique index `move_open` allows one open move of a workspace on each
//! side.

use rusqlite::{OptionalExtension, params};

use crate::{Result, Store, StoreError};

/// The columns of a row, in the order that `move_of` reads them.
const COLUMNS: &str = "move_id, workspace_id, side, manifest, include_shared, target_host_id, \
                       organization_id, project_id, state, created_ms, done_ms";

/// Which side of a move a row is: the column `side`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MoveSide {
    /// `out`: this host is the source.
    Out,
    /// `in`: this host is the target.
    In,
}

/// The column `state` of a row.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MoveRowState {
    /// `open`: the move runs, or stopped and can go on.
    Open,
    /// `finished`: `move_out_finish` (source) or step 14 of `move_in_finish`
    /// (target) ended it.
    Finished,
    /// `cancelled`: `move_cancel`, a stale move (7.7 step 4), the way back
    /// to `READY` of a source (7.3), or the removal of a half-made copy
    /// (7.9).
    Cancelled,
}

/// One row of `move`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MoveRow {
    pub move_id: String,
    pub workspace_id: String,
    pub side: MoveSide,
    /// The encoded `pb::MoveManifest`. Empty on the source until step 5 of
    /// `move_out_prepare`.
    pub manifest: Vec<u8>,
    /// Source: the entries of `include_shared` of the prepare (the column
    /// holds them as a JSON array of texts).
    pub include_shared: Vec<String>,
    /// Source: the `Welcome.host_id` of the target, which `move_out_finish`
    /// writes as `moved_to_host_id`.
    pub target_host_id: String,
    /// Target: `organization_id` of the `move_in_begin` that opened it.
    pub organization_id: String,
    /// Target: `project_id` of that `move_in_begin`. Empty: none chosen.
    pub project_id: String,
    pub state: MoveRowState,
    pub created_ms: u64,
    /// When it was finished or cancelled. `None` while it is open.
    pub done_ms: Option<u64>,
}

impl MoveSide {
    /// The text of the column `side`.
    fn text(self) -> &'static str {
        match self {
            MoveSide::Out => "out",
            MoveSide::In => "in",
        }
    }
}

impl MoveRowState {
    /// The text of the column `state`.
    fn text(self) -> &'static str {
        match self {
            MoveRowState::Open => "open",
            MoveRowState::Finished => "finished",
            MoveRowState::Cancelled => "cancelled",
        }
    }
}

/// A time of the caller as the column holds it. Above `i64::MAX` it does
/// not fit: `Invalid`.
fn column_ms(value: u64, column: &str) -> Result<i64> {
    i64::try_from(value).map_err(|_| StoreError::Invalid(format!("move.{column} does not fit the store: {value}")))
}

/// A time of the store as a row holds it.
fn row_ms(value: i64, column: &str) -> Result<u64> {
    u64::try_from(value).map_err(|_| StoreError::Corrupt(format!("move.{column} holds {value}")))
}

/// Reads one row of `move`, its columns in the order of `COLUMNS`.
fn move_of(row: &rusqlite::Row<'_>) -> Result<MoveRow> {
    let move_id: String = row.get(0)?;
    let side = match row.get::<_, String>(2)?.as_str() {
        "out" => MoveSide::Out,
        "in" => MoveSide::In,
        other => return Err(StoreError::Corrupt(format!("move {move_id}: the side {other}"))),
    };
    let include_shared: String = row.get(4)?;
    let include_shared: Vec<String> =
        serde_json::from_str(&include_shared).map_err(|error| StoreError::Corrupt(format!("move {move_id}: include_shared: {error}")))?;
    let state = match row.get::<_, String>(8)?.as_str() {
        "open" => MoveRowState::Open,
        "finished" => MoveRowState::Finished,
        "cancelled" => MoveRowState::Cancelled,
        other => return Err(StoreError::Corrupt(format!("move {move_id}: the state {other}"))),
    };
    let done_ms: Option<i64> = row.get(10)?;
    Ok(MoveRow {
        workspace_id: row.get(1)?,
        side,
        manifest: row.get(3)?,
        include_shared,
        target_host_id: row.get(5)?,
        organization_id: row.get(6)?,
        project_id: row.get(7)?,
        state,
        created_ms: row_ms(row.get(9)?, "created_ms")?,
        done_ms: done_ms.map(|ms| row_ms(ms, "done_ms")).transpose()?,
        move_id,
    })
}

impl Store {
    /// The rows that `filter` (SQL after `WHERE`, with `?1` and `?2`)
    /// selects, in the order of `order`.
    fn moves_where(&self, filter: &str, order: &str, values: impl rusqlite::Params) -> Result<Vec<MoveRow>> {
        let mut statement = self
            .conn()
            .prepare(&format!("SELECT {COLUMNS} FROM move WHERE {filter} ORDER BY {order}"))?;
        let mut rows = statement.query(values)?;
        let mut out = Vec::new();
        while let Some(row) = rows.next()? {
            out.push(move_of(row)?);
        }
        Ok(out)
    }

    /// The `state` of the row of `move_id`. `NotFound` for no such row.
    fn move_state(&self, move_id: &str) -> Result<MoveRowState> {
        self.move_row(move_id)?
            .map(|row| row.state)
            .ok_or_else(|| StoreError::NotFound(format!("move {move_id}")))
    }
}

impl Store {
    /// Writes a new row as it is given. `StoreError::Exists` when a row has
    /// that `move_id`, or when the workspace has an open move on that side
    /// already (the index `move_open`); nothing is written then. A value that
    /// does not fit its column (a time above `i64::MAX`) is
    /// `StoreError::Invalid`.
    pub fn insert_move(&self, row: &MoveRow) -> Result<()> {
        let created_ms = column_ms(row.created_ms, "created_ms")?;
        let done_ms = row.done_ms.map(|ms| column_ms(ms, "done_ms")).transpose()?;
        let include_shared =
            serde_json::to_string(&row.include_shared).map_err(|error| StoreError::Invalid(format!("move.include_shared: {error}")))?;
        let written = self.conn().execute(
            &format!("INSERT INTO move ({COLUMNS}) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)"),
            params![
                row.move_id,
                row.workspace_id,
                row.side.text(),
                row.manifest,
                include_shared,
                row.target_host_id,
                row.organization_id,
                row.project_id,
                row.state.text(),
                created_ms,
                done_ms,
            ],
        );
        match written {
            Ok(_) => Ok(()),
            Err(rusqlite::Error::SqliteFailure(code, _))
                if code.extended_code == rusqlite::ffi::SQLITE_CONSTRAINT_UNIQUE
                    || code.extended_code == rusqlite::ffi::SQLITE_CONSTRAINT_PRIMARYKEY =>
            {
                Err(StoreError::Exists(format!(
                    "move {}, or an open move of the workspace {} on that side",
                    row.move_id, row.workspace_id
                )))
            }
            Err(error) => Err(error.into()),
        }
    }

    /// The row of `move_id`, in any state. `None` for no such row.
    pub fn move_row(&self, move_id: &str) -> Result<Option<MoveRow>> {
        self.conn()
            .query_row(&format!("SELECT {COLUMNS} FROM move WHERE move_id = ?1"), params![move_id], |row| {
                Ok(move_of(row))
            })
            .optional()?
            .transpose()
    }

    /// The open row of a workspace on one side. `None` when it has none.
    pub fn open_move_of(&self, workspace_id: &str, side: MoveSide) -> Result<Option<MoveRow>> {
        let rows = self.moves_where(
            "workspace_id = ?1 AND side = ?2 AND state = 'open'",
            "move_id",
            params![workspace_id, side.text()],
        )?;
        Ok(rows.into_iter().next())
    }

    /// The newest finished row of a workspace on one side (the greatest
    /// `done_ms`): the move that made a `MOVED` row, for "Remove the old
    /// copy" (7.12). `None` when it has none.
    pub fn finished_move_of(&self, workspace_id: &str, side: MoveSide) -> Result<Option<MoveRow>> {
        let rows = self.moves_where(
            "workspace_id = ?1 AND side = ?2 AND state = 'finished'",
            "done_ms DESC, created_ms DESC, move_id DESC LIMIT 1",
            params![workspace_id, side.text()],
        )?;
        Ok(rows.into_iter().next())
    }

    /// Every row, in the order of `created_ms`, then of the ID: for the
    /// check `moves` of `doctor` (7.10) and for the tests.
    pub fn moves(&self) -> Result<Vec<MoveRow>> {
        self.moves_where("1", "created_ms, move_id", params![])
    }

    /// Sets the manifest of an open row (step 5 of `move_out_prepare`).
    /// `StoreError::NotFound` for no such row, `StoreError::Refused` for a
    /// row that is not open.
    pub fn set_move_manifest(&self, move_id: &str, manifest: &[u8]) -> Result<()> {
        if self.move_state(move_id)? != MoveRowState::Open {
            return Err(StoreError::Refused(format!("the move {move_id} is not open")));
        }
        self.conn().execute(
            "UPDATE move SET manifest = ?2 WHERE move_id = ?1 AND state = 'open'",
            params![move_id, manifest],
        )?;
        Ok(())
    }

    /// Ends an open row: `state` becomes `finished` or `cancelled` (never
    /// `open`: `StoreError::Invalid`) and `done_ms` is set. A row that is
    /// ended already keeps its state and its time, and this is no error: a
    /// step that runs again ends here too. `StoreError::NotFound` for no
    /// such row.
    pub fn end_move(&self, move_id: &str, state: MoveRowState, now_ms: u64) -> Result<()> {
        if state == MoveRowState::Open {
            return Err(StoreError::Invalid("a move ends as finished or cancelled, never open".into()));
        }
        let done_ms = column_ms(now_ms, "done_ms")?;
        // An ended row keeps its state and its time.
        if self.move_state(move_id)? != MoveRowState::Open {
            return Ok(());
        }
        self.conn().execute(
            "UPDATE move SET state = ?2, done_ms = ?3 WHERE move_id = ?1 AND state = 'open'",
            params![move_id, state.text(), done_ms],
        )?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn store() -> Store {
        Store::open_in_memory(1).expect("the store")
    }

    fn row(move_id: &str, workspace_id: &str, side: MoveSide, state: MoveRowState, created_ms: u64) -> MoveRow {
        MoveRow {
            move_id: move_id.into(),
            workspace_id: workspace_id.into(),
            side,
            manifest: Vec::new(),
            include_shared: Vec::new(),
            target_host_id: String::new(),
            organization_id: String::new(),
            project_id: String::new(),
            state,
            created_ms,
            done_ms: (state != MoveRowState::Open).then_some(created_ms + 1),
        }
    }

    fn ids(rows: &[MoveRow]) -> Vec<&str> {
        rows.iter().map(|row| row.move_id.as_str()).collect()
    }

    /// The index `move_open`: one open move of a workspace on each side. A
    /// second one, or a taken ID, is `Exists` and writes nothing; the other
    /// side and an ended row do not count.
    #[test]
    fn e806a_second_open_move_exists() {
        let store = store();
        store
            .insert_move(&row("m1", "w", MoveSide::Out, MoveRowState::Open, 1))
            .expect("the first");
        let second = store.insert_move(&row("m2", "w", MoveSide::Out, MoveRowState::Open, 2));
        assert!(matches!(second, Err(StoreError::Exists(_))), "{second:?}");
        let taken = store.insert_move(&row("m1", "x", MoveSide::In, MoveRowState::Open, 3));
        assert!(matches!(taken, Err(StoreError::Exists(_))), "{taken:?}");
        assert_eq!(ids(&store.moves().expect("read")), ["m1"]);

        store
            .insert_move(&row("m3", "w", MoveSide::In, MoveRowState::Open, 4))
            .expect("the other side");
        store
            .insert_move(&row("m4", "w", MoveSide::Out, MoveRowState::Cancelled, 5))
            .expect("an ended row");
        store.end_move("m1", MoveRowState::Cancelled, 6).expect("ended");
        store
            .insert_move(&row("m5", "w", MoveSide::Out, MoveRowState::Open, 7))
            .expect("a new open move");
        let open = store.open_move_of("w", MoveSide::Out).expect("read").expect("an open move");
        assert_eq!(open.move_id, "m5");
        assert_eq!(store.open_move_of("w", MoveSide::In).expect("read").expect("open").move_id, "m3");
        assert!(store.open_move_of("x", MoveSide::Out).expect("read").is_none());
    }

    /// A row that ended keeps its first state and time; `Open` is no end;
    /// an unknown row is `NotFound`.
    #[test]
    fn e806a_end_move_keeps_the_first_end() {
        let store = store();
        store
            .insert_move(&row("m", "w", MoveSide::Out, MoveRowState::Open, 1))
            .expect("insert");
        let open = store.end_move("m", MoveRowState::Open, 5);
        assert!(matches!(open, Err(StoreError::Invalid(_))), "{open:?}");
        store.end_move("m", MoveRowState::Cancelled, 5).expect("cancelled");
        store.end_move("m", MoveRowState::Finished, 9).expect("again: no error");
        let ended = store.move_row("m").expect("read").expect("the row");
        assert_eq!((ended.state, ended.done_ms), (MoveRowState::Cancelled, Some(5)));
        let unknown = store.end_move("none", MoveRowState::Cancelled, 5);
        assert!(matches!(unknown, Err(StoreError::NotFound(_))), "{unknown:?}");
        assert!(store.move_row("none").expect("read").is_none());
    }

    /// The manifest of an open row is written; a row that is not open is
    /// `Refused` and keeps its manifest; an unknown row is `NotFound`.
    #[test]
    fn e806a_manifest_of_an_open_row_only() {
        let store = store();
        store
            .insert_move(&row("m", "w", MoveSide::Out, MoveRowState::Open, 1))
            .expect("insert");
        store.set_move_manifest("m", b"\x0a\x01m").expect("set");
        assert_eq!(store.move_row("m").expect("read").expect("row").manifest, b"\x0a\x01m");
        store.end_move("m", MoveRowState::Finished, 2).expect("finished");
        let refused = store.set_move_manifest("m", b"other");
        assert!(matches!(refused, Err(StoreError::Refused(_))), "{refused:?}");
        assert_eq!(store.move_row("m").expect("read").expect("row").manifest, b"\x0a\x01m");
        let unknown = store.set_move_manifest("none", b"x");
        assert!(matches!(unknown, Err(StoreError::NotFound(_))), "{unknown:?}");
    }

    /// The newest finished row of a workspace and side, by `done_ms`;
    /// `moves` in the order of `created_ms`, then of the ID.
    #[test]
    fn e806a_finished_move_takes_the_newest() {
        let store = store();
        let mut old = row("b-old", "w", MoveSide::Out, MoveRowState::Finished, 30);
        old.done_ms = Some(40);
        let mut new = row("a-new", "w", MoveSide::Out, MoveRowState::Finished, 10);
        new.done_ms = Some(50);
        let mut cancelled = row("c", "w", MoveSide::Out, MoveRowState::Cancelled, 10);
        cancelled.done_ms = Some(90);
        let mut other_side = row("d", "w", MoveSide::In, MoveRowState::Finished, 5);
        other_side.done_ms = Some(99);
        for row in [&old, &new, &cancelled, &other_side] {
            store.insert_move(row).expect("insert");
        }
        store
            .insert_move(&row("e", "w", MoveSide::Out, MoveRowState::Open, 60))
            .expect("open");
        let newest = store.finished_move_of("w", MoveSide::Out).expect("read").expect("a finished row");
        assert_eq!(newest, new);
        assert_eq!(store.finished_move_of("w", MoveSide::In).expect("read"), Some(other_side));
        assert!(store.finished_move_of("x", MoveSide::Out).expect("read").is_none());
        assert_eq!(ids(&store.moves().expect("read")), ["d", "a-new", "c", "b-old", "e"]);
    }

    /// Every field comes back as it went in; `include_shared` is a JSON
    /// array of texts in its column.
    #[test]
    fn e806a_include_shared_round_trip() {
        let store = store();
        let mut sent = row("m", "w", MoveSide::Out, MoveRowState::Open, 7);
        sent.include_shared = vec!["data".into(), "a \"b\"/c".into(), "é".into()];
        sent.manifest = vec![0, 1, 2, 255];
        sent.target_host_id = "t".into();
        sent.organization_id = "o".into();
        sent.project_id = "p".into();
        store.insert_move(&sent).expect("insert");
        assert_eq!(store.move_row("m").expect("read"), Some(sent));
        let column: String = store
            .conn()
            .query_row("SELECT include_shared FROM move WHERE move_id = 'm'", [], |row| row.get(0))
            .expect("the column");
        assert_eq!(column, r#"["data","a \"b\"/c","é"]"#);
        store
            .insert_move(&row("n", "x", MoveSide::Out, MoveRowState::Open, 8))
            .expect("insert");
        assert_eq!(
            store.move_row("n").expect("read").expect("row").include_shared,
            Vec::<String>::new()
        );
    }

    /// A time above `i64::MAX` does not fit its column: `Invalid`, and
    /// nothing is written. `i64::MAX` itself fits.
    #[test]
    fn e806a_time_above_i64_max() {
        let store = store();
        let above = i64::MAX as u64 + 1;
        let created = store.insert_move(&row("m", "w", MoveSide::Out, MoveRowState::Open, above));
        assert!(matches!(created, Err(StoreError::Invalid(_))), "{created:?}");
        let mut done = row("m", "w", MoveSide::Out, MoveRowState::Finished, 1);
        done.done_ms = Some(u64::MAX);
        let ended = store.insert_move(&done);
        assert!(matches!(ended, Err(StoreError::Invalid(_))), "{ended:?}");
        assert!(store.moves().expect("read").is_empty());

        store
            .insert_move(&row("m", "w", MoveSide::Out, MoveRowState::Open, i64::MAX as u64))
            .expect("the highest time");
        let now = store.end_move("m", MoveRowState::Cancelled, above);
        assert!(matches!(now, Err(StoreError::Invalid(_))), "{now:?}");
        let kept = store.move_row("m").expect("read").expect("row");
        assert_eq!(
            (kept.state, kept.created_ms, kept.done_ms),
            (MoveRowState::Open, i64::MAX as u64, None)
        );
    }
}
