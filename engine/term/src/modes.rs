//! Card E5a. The engine's own mode tracking. CONTRACTS.md section 7.6.
//!
//! The `vt100` crate keeps the screen, but it forgets many modes: focus
//! reports, the keyboard protocol flags, the scroll region and others. This
//! tracker keeps them, so that a snapshot can set them again.
//!
//! The caller is `screen.rs`. It parses the output with the `vte` crate and
//! calls one method here for each finished sequence. The tracker never sees
//! plain text.

use pitwall_core::not_built;

/// The modes of one terminal that a snapshot must set again.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ModeTracker {
    _private: (),
}

impl ModeTracker {
    /// A terminal in its start state: no private mode was ever set, no
    /// keyboard flags, no scroll region, an empty title.
    pub fn new() -> ModeTracker {
        not_built("E5a")
    }

    /// One CSI sequence, as `vte::Perform::csi_dispatch` gives it.
    ///
    /// `params` holds the first value of each parameter. `intermediates`
    /// holds the private marker first (`?`, `>`, `<` or `=`) when the
    /// sequence has one, then the intermediate bytes. `action` is the final
    /// byte.
    ///
    /// The tracker reacts to these and ignores every other sequence:
    ///
    /// - `CSI ? Pm h` and `CSI ? Pm l`: each mode number is now on or off.
    /// - `CSI > flags u`: push `flags` on the keyboard stack. The stack holds
    ///   at most `limits::KEYBOARD_STACK_MAX` entries: a push on a full stack
    ///   drops the entry at the bottom first.
    /// - `CSI < n u`: pop `n` entries (no parameter or 0: one entry).
    /// - `CSI = flags ; mode u`: change the top entry. Mode 1 or none: set to
    ///   `flags`. Mode 2: add the bits. Mode 3: remove the bits. With an empty
    ///   stack, the change makes the first entry.
    /// - `CSI top ; bottom r` with no marker: the scroll region. No
    ///   parameters, or `top` 0 or 1 with no `bottom`: no region. A `top` of
    ///   2 or more with no `bottom` (or a `bottom` of 0): the region from
    ///   `top` to the last row, kept as `(top, 0)`.
    /// - `CSI ! p` (soft reset): the same as `reset`, but the title stays.
    pub fn csi(&mut self, params: &[u16], intermediates: &[u8], action: char) {
        let _ = (params, intermediates, action);
        not_built("E5a")
    }

    /// One escape sequence, as `vte::Perform::esc_dispatch` gives it.
    /// `ESC c` (full reset) is the same as `reset`. Everything else is
    /// ignored.
    pub fn esc(&mut self, intermediates: &[u8], byte: u8) {
        let _ = (intermediates, byte);
        not_built("E5a")
    }

    /// One OSC sequence, as `vte::Perform::osc_dispatch` gives it.
    /// `OSC 0 ; text` and `OSC 2 ; text` set the title. The parser cuts an
    /// OSC at each `;`, so the title is every part after the first, joined
    /// with `;` again. A title that is not UTF-8 is read with replacement
    /// characters. A title over `limits::TITLE_MAX_BYTES` bytes is cut at
    /// the last character border at or under that length. Everything else is
    /// ignored.
    pub fn osc(&mut self, params: &[&[u8]]) {
        let _ = params;
        not_built("E5a")
    }

    /// Back to the start state of `new`.
    pub fn reset(&mut self) {
        not_built("E5a")
    }

    /// `Some(true)` when the private mode was last set on, `Some(false)` when
    /// it was last set off, `None` when no sequence ever named it.
    pub fn private_mode(&self, mode: u16) -> Option<bool> {
        let _ = mode;
        not_built("E5a")
    }

    /// The top entry of the keyboard stack. 0 when the stack is empty.
    pub fn keyboard_flags(&self) -> u16 {
        not_built("E5a")
    }

    /// The scroll region as `(top, bottom)`, rows counted from 1. A `bottom`
    /// of 0 means the last row.
    pub fn scroll_region(&self) -> Option<(u16, u16)> {
        not_built("E5a")
    }

    /// The window title.
    pub fn title(&self) -> &str {
        not_built("E5a")
    }

    /// The bytes that bring a terminal in its start state to the tracked
    /// state. In this order:
    ///
    /// 1. For each private mode that was ever named, in rising number order:
    ///    `CSI ? n h` or `CSI ? n l`. Left out, because `vt100` writes them
    ///    itself: 1, 9, 25, 47, 1000, 1002, 1003, 1005, 1006, 1049, 2004.
    ///    Left out, because it holds only while a program draws: 2026.
    /// 2. For each entry of the keyboard stack, from the bottom:
    ///    `CSI > flags u`.
    /// 3. The scroll region, when there is one: `CSI top ; bottom r`, or
    ///    `CSI top r` when the bottom is 0.
    /// 4. The title, when it is not empty: `OSC 2 ; title BEL`.
    ///
    /// The scroll region moves the cursor to the top. So the caller writes
    /// the cursor position after these bytes.
    pub fn restore(&self) -> Vec<u8> {
        not_built("E5a")
    }
}
