//! Card E5a. The engine's own mode tracking. CONTRACTS.md section 7.6.
//!
//! The `vt100` crate keeps the screen, but it forgets many modes: focus
//! reports, the keyboard protocol flags, the scroll region and others. This
//! tracker keeps them, so that a snapshot can set them again.
//!
//! The caller is `screen.rs`. It parses the output with the `vte` crate and
//! calls one method here for each finished sequence. The tracker never sees
//! plain text.

use std::collections::BTreeMap;

use pitwall_core::limits;

/// Private modes that `restore` does not write: `vt100` keeps them itself,
/// 2026 holds only while a program draws, and 6 (the origin mode) changes
/// what a cursor position means, so the screen model writes it itself, after
/// the cursor is in its place.
const RESTORE_SKIP: [u16; 13] = [1, 6, 9, 25, 47, 1000, 1002, 1003, 1005, 1006, 1049, 2004, 2026];

/// The modes of one terminal that a snapshot must set again.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ModeTracker {
    private_modes: BTreeMap<u16, bool>,
    keyboard_stack: Vec<u16>,
    scroll_region: Option<(u16, u16)>,
    title: String,
}

impl ModeTracker {
    /// A terminal in its start state: no private mode was ever set, no
    /// keyboard flags, no scroll region, an empty title.
    pub fn new() -> ModeTracker {
        ModeTracker::default()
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
        let marker = intermediates.first().copied();
        match action {
            'h' | 'l' if marker == Some(b'?') => {
                let on = action == 'h';
                for &mode in params {
                    self.private_modes.insert(mode, on);
                }
            }
            'u' => match marker {
                Some(b'>') => self.push_keyboard(params.first().copied().unwrap_or(0)),
                Some(b'<') => {
                    let n = params.first().copied().unwrap_or(0);
                    self.pop_keyboard(if n == 0 { 1 } else { n });
                }
                Some(b'=') => {
                    let flags = params.first().copied().unwrap_or(0);
                    let mode = params.get(1).copied().unwrap_or(1);
                    self.change_keyboard(flags, mode);
                }
                _ => {}
            },
            'r' if intermediates.is_empty() => self.set_scroll_region(params),
            'p' if intermediates == b"!" => self.reset_keep_title(),
            _ => {}
        }
    }

    /// One escape sequence, as `vte::Perform::esc_dispatch` gives it.
    /// `ESC c` (full reset) is the same as `reset`. Everything else is
    /// ignored.
    pub fn esc(&mut self, intermediates: &[u8], byte: u8) {
        if byte == b'c' && intermediates.is_empty() {
            self.reset();
        }
    }

    /// One OSC sequence, as `vte::Perform::osc_dispatch` gives it.
    /// `OSC 0 ; text` and `OSC 2 ; text` set the title. The parser cuts an
    /// OSC at each `;`, so the title is every part after the first, joined
    /// with `;` again. A title that is not UTF-8 is read with replacement
    /// characters. A title over `limits::TITLE_MAX_BYTES` bytes is cut at
    /// the last character border at or under that length. Everything else is
    /// ignored.
    pub fn osc(&mut self, params: &[&[u8]]) {
        if params.len() < 2 {
            return;
        }
        if params[0] != b"0" && params[0] != b"2" {
            return;
        }
        let mut joined = Vec::new();
        for (i, part) in params[1..].iter().enumerate() {
            if i > 0 {
                joined.push(b';');
            }
            joined.extend_from_slice(part);
        }
        let mut text = String::from_utf8_lossy(&joined).into_owned();
        if text.len() > limits::TITLE_MAX_BYTES {
            let mut end = limits::TITLE_MAX_BYTES;
            while end > 0 && !text.is_char_boundary(end) {
                end -= 1;
            }
            text.truncate(end);
        }
        self.title = text;
    }

    /// Back to the start state of `new`.
    pub fn reset(&mut self) {
        self.private_modes.clear();
        self.keyboard_stack.clear();
        self.scroll_region = None;
        self.title.clear();
    }

    /// `Some(true)` when the private mode was last set on, `Some(false)` when
    /// it was last set off, `None` when no sequence ever named it.
    pub fn private_mode(&self, mode: u16) -> Option<bool> {
        self.private_modes.get(&mode).copied()
    }

    /// The top entry of the keyboard stack. 0 when the stack is empty.
    pub fn keyboard_flags(&self) -> u16 {
        self.keyboard_stack.last().copied().unwrap_or(0)
    }

    /// The scroll region as `(top, bottom)`, rows counted from 1. A `bottom`
    /// of 0 means the last row.
    pub fn scroll_region(&self) -> Option<(u16, u16)> {
        self.scroll_region
    }

    /// Forgets the scroll region. A terminal drops it when its size changes.
    pub fn clear_scroll_region(&mut self) {
        self.scroll_region = None;
    }

    /// The window title.
    pub fn title(&self) -> &str {
        &self.title
    }

    /// The bytes that bring a terminal in its start state to the tracked
    /// state. In this order:
    ///
    /// 1. For each private mode that was ever named, in rising number order:
    ///    `CSI ? n h` or `CSI ? n l`. Left out, because `vt100` writes them
    ///    itself: 1, 9, 25, 47, 1000, 1002, 1003, 1005, 1006, 1049, 2004.
    ///    Left out, because the screen model writes it after the cursor: 6.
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
        let mut out = Vec::new();
        for (&mode, &on) in &self.private_modes {
            if RESTORE_SKIP.contains(&mode) {
                continue;
            }
            let final_byte = if on { 'h' } else { 'l' };
            out.extend_from_slice(format!("\x1b[?{mode}{final_byte}").as_bytes());
        }
        for &flags in &self.keyboard_stack {
            out.extend_from_slice(format!("\x1b[>{flags}u").as_bytes());
        }
        match self.scroll_region {
            Some((top, 0)) => out.extend_from_slice(format!("\x1b[{top}r").as_bytes()),
            Some((top, bottom)) => out.extend_from_slice(format!("\x1b[{top};{bottom}r").as_bytes()),
            None => {}
        }
        if !self.title.is_empty() {
            out.extend_from_slice(format!("\x1b]2;{}\x07", self.title).as_bytes());
        }
        out
    }

    fn reset_keep_title(&mut self) {
        self.private_modes.clear();
        self.keyboard_stack.clear();
        self.scroll_region = None;
    }

    fn push_keyboard(&mut self, flags: u16) {
        if self.keyboard_stack.len() >= limits::KEYBOARD_STACK_MAX {
            self.keyboard_stack.remove(0);
        }
        self.keyboard_stack.push(flags);
    }

    fn pop_keyboard(&mut self, n: u16) {
        for _ in 0..n {
            self.keyboard_stack.pop();
        }
    }

    fn change_keyboard(&mut self, flags: u16, mode: u16) {
        match self.keyboard_stack.last_mut() {
            Some(top) => match mode {
                2 => *top |= flags,
                3 => *top &= !flags,
                _ => *top = flags,
            },
            // An empty stack is flags 0. To remove bits from 0 leaves 0.
            None => self.keyboard_stack.push(if mode == 3 { 0 } else { flags }),
        }
    }

    fn set_scroll_region(&mut self, params: &[u16]) {
        let top = match params.first() {
            Some(&top) => top,
            None => {
                self.scroll_region = None;
                return;
            }
        };
        let bottom = params.get(1).copied().unwrap_or(0);
        if top <= 1 && bottom == 0 {
            self.scroll_region = None;
        } else {
            self.scroll_region = Some((top, bottom));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e05a_several_modes_in_one_sequence_skip_the_left_out_ones() {
        let mut tracker = ModeTracker::new();
        tracker.csi(&[4, 1049, 1004, 2026], b"?", 'h');
        assert_eq!(tracker.private_mode(1049), Some(true));
        assert_eq!(tracker.private_mode(2026), Some(true));
        assert_eq!(tracker.restore(), b"\x1b[?4h\x1b[?1004h");
    }

    #[test]
    fn e05a_scroll_region_with_a_real_bottom() {
        let mut tracker = ModeTracker::new();
        tracker.csi(&[3, 9], b"", 'r');
        assert_eq!(tracker.scroll_region(), Some((3, 9)));
        tracker.csi(&[1, 9], b"", 'r');
        assert_eq!(tracker.scroll_region(), Some((1, 9)), "a top of 1 with a bottom is a region");
        assert_eq!(tracker.restore(), b"\x1b[1;9r");
    }

    #[test]
    fn e05a_soft_reset_keeps_only_the_title() {
        let mut tracker = ModeTracker::new();
        tracker.osc(&[b"2", b"kept"]);
        tracker.csi(&[6], b"?", 'h');
        tracker.csi(&[2], b">", 'u');
        tracker.csi(&[3, 9], b"", 'r');
        tracker.csi(&[], b"!", 'p');
        assert_eq!(tracker.private_mode(6), None);
        assert_eq!(tracker.keyboard_flags(), 0);
        assert_eq!(tracker.scroll_region(), None);
        assert_eq!(tracker.title(), "kept");
        assert_eq!(tracker.restore(), b"\x1b]2;kept\x07");
    }
}
