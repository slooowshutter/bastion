//! Cutting a text at a character border, written once for every crate
//! (fix wave of 25 Nov 2026, brief "agent"). A cut text keeps its start.

/// The start of `text` that fits in `max` bytes, cut at a character border.
pub fn head(text: &str, max: usize) -> &str {
    &text[..text.floor_char_boundary(max)]
}

/// Cuts `text` to `head(text, max)`. True when it was longer.
pub fn shorten(text: &mut String, max: usize) -> bool {
    let end = text.floor_char_boundary(max);
    let cut = end < text.len();
    text.truncate(end);
    cut
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn agent_a_cut_ends_at_a_character_border() {
        // "é" is two bytes: a cut inside it keeps the byte before it.
        assert_eq!(head("aé", 2), "a");
        assert_eq!(head("aé", 3), "aé");
        assert_eq!(head("aé", 99), "aé");
        assert_eq!(head("", 0), "");
        assert_eq!(head("é", 1), "");
    }

    #[test]
    fn agent_shorten_says_whether_it_cut() {
        let mut text = "héllo".to_string();
        assert!(!shorten(&mut text, 6));
        assert_eq!(text, "héllo");
        assert!(shorten(&mut text, 2));
        assert_eq!(text, "h");
        assert!(shorten(&mut text, 0));
        assert_eq!(text, "");
    }
}
