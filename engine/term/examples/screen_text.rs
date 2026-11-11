//! Lead tool for fixtures. Feeds a recording to the `vt100` crate and prints
//! the text of the screen, one line for each row. With a third argument N it
//! stops after N bytes.
//!
//!   cargo run -p pitwall-term --example screen_text -- <recording.bin> [bytes]
//!
//! The size comes from the `.json` file beside the recording.

use std::num::NonZeroU16;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = std::env::args().skip(1);
    let path = std::path::PathBuf::from(
        args.next()
            .ok_or("usage: screen_text <recording.bin> [bytes]")?,
    );
    let limit: Option<usize> = args.next().map(|n| n.parse()).transpose()?;
    let meta: serde_json::Value =
        serde_json::from_slice(&std::fs::read(path.with_extension("json"))?)?;
    let cols = NonZeroU16::new(meta["cols"].as_u64().ok_or("cols")? as u16).ok_or("cols is 0")?;
    let rows = NonZeroU16::new(meta["rows"].as_u64().ok_or("rows")? as u16).ok_or("rows is 0")?;
    let bytes = std::fs::read(&path)?;
    let bytes = &bytes[..limit.unwrap_or(bytes.len()).min(bytes.len())];
    let mut parser = vt100::Parser::new(rows, cols, 0);
    parser.process(bytes);
    for row in parser.screen().rows(0, cols.get()) {
        println!("{}", row.trim_end());
    }
    Ok(())
}
