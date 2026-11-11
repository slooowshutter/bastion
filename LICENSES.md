# License list

ARCHITECTURE.md section 3: every dependency is MIT, Apache 2.0, BSD or ISC. `scripts/gate.sh` checks the Rust side with `cargo deny` and `engine/deny.toml`, and the Swift side against the table below.

## Rust

The full list is `cargo deny list` in `engine/`. Two crates carry a license outside the list. Both are used only while the engine is built, and no byte of them ships.

| Crate | License | Why it is there |
|---|---|---|
| `foldhash` | Zlib | `prost-build` uses it at build time, through `petgraph` and `hashbrown` |
| `unicode-ident` | (MIT or Apache 2.0) and Unicode 3.0 | Every proc macro uses it at build time |

## Swift

Every package that `Package.resolved` of `apple/PitwallKit` or `apple/MacApp` pins must be in this table.

| Package | Version | License | Used by |
|---|---|---|---|
| swift-protobuf | 1.39.0 | Apache 2.0 | PitwallKit |
| swiftterm | 1.99.3 | MIT | MacApp |
| swift-argument-parser | 1.8.2 | Apache 2.0 | Pinned by SwiftTerm for its own tools. Not linked into the app |
| swift-png | 4.5.2 | Apache 2.0 | Pinned by SwiftTerm for Linux and Windows. Not linked on a Mac |
| h | 1.0.1 | Apache 2.0 | Pinned by swift-png. Not linked on a Mac |

## Tools, not shipped

`protoc`, `cargo-deny`, `cargo-zigbuild`, `zig`, `xcodegen`, `tmux` (recordings) and the design explorer in `design/explorer` are tools. Nothing of them is in a binary.
