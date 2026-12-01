# License list

ARCHITECTURE.md section 3: every dependency is MIT, Apache 2.0, BSD or ISC. `scripts/gate.sh` checks the Rust side with `cargo deny` and `engine/deny.toml`, and the Swift side against the table below.

## Rust

The full list is `cargo deny list` in `engine/`. Four crates carry a license outside the list. Two are used only while the engine is built, and no byte of them ships: `foldhash` and `unicode-ident`. Two ship in the engine since part 13: `unicode-normalization` and `unicode-properties` (CONTRACTS-13.md decision 8, the owner said yes on 22 Nov 2026).

| Crate | License | Why it is there |
|---|---|---|
| `foldhash` | Zlib | `prost-build` uses it at build time, through `petgraph` and `hashbrown` |
| `unicode-ident` | (MIT or Apache 2.0) and Unicode 3.0 | Every proc macro uses it at build time |
| `unicode-normalization` | (MIT or Apache 2.0) and Unicode 3.0 | Ships. `tokio-postgres` prepares a SCRAM password with it (SASLprep), through `stringprep` |
| `unicode-properties` | (MIT or Apache 2.0) and Unicode 3.0 | Ships. The same SASLprep, through `stringprep` |

Unicode 3.0 asks that its notice go with the software or its documentation. This is it, as the two crates that ship carry it (`unicode-normalization` says 1991-2023, `unicode-properties` 1991-2026):

```
UNICODE LICENSE V3

COPYRIGHT AND PERMISSION NOTICE

Copyright © 1991-2026 Unicode, Inc.

NOTICE TO USER: Carefully read the following legal agreement. BY
DOWNLOADING, INSTALLING, COPYING OR OTHERWISE USING DATA FILES, AND/OR
SOFTWARE, YOU UNEQUIVOCALLY ACCEPT, AND AGREE TO BE BOUND BY, ALL OF THE
TERMS AND CONDITIONS OF THIS AGREEMENT. IF YOU DO NOT AGREE, DO NOT
DOWNLOAD, INSTALL, COPY, DISTRIBUTE OR USE THE DATA FILES OR SOFTWARE.

Permission is hereby granted, free of charge, to any person obtaining a
copy of data files and any associated documentation (the "Data Files") or
software and any associated documentation (the "Software") to deal in the
Data Files or Software without restriction, including without limitation
the rights to use, copy, modify, merge, publish, distribute, and/or sell
copies of the Data Files or Software, and to permit persons to whom the
Data Files or Software are furnished to do so, provided that either (a)
this copyright and permission notice appear with all copies of the Data
Files or Software, or (b) this copyright and permission notice appear in
associated Documentation.

THE DATA FILES AND SOFTWARE ARE PROVIDED "AS IS", WITHOUT WARRANTY OF ANY
KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT OF
THIRD PARTY RIGHTS.

IN NO EVENT SHALL THE COPYRIGHT HOLDER OR HOLDERS INCLUDED IN THIS NOTICE
BE LIABLE FOR ANY CLAIM, OR ANY SPECIAL INDIRECT OR CONSEQUENTIAL DAMAGES,
OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS,
WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION,
ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THE DATA
FILES OR SOFTWARE.

Except as contained in this notice, the name of a copyright holder shall
not be used in advertising or otherwise to promote the sale, use or other
dealings in these Data Files or Software without prior written
authorization of the copyright holder.
```

## Swift

Every package that `Package.resolved` of `apple/BastionKit` or `apple/MacApp` pins must be in this table.

| Package | Version | License | Used by |
|---|---|---|---|
| swift-protobuf | 1.39.0 | Apache 2.0 | BastionKit |
| swiftterm | 1.99.3 | MIT | MacApp |
| swift-argument-parser | 1.8.2 | Apache 2.0 | Pinned by SwiftTerm for its own tools. Not linked into the app |
| swift-png | 4.5.2 | Apache 2.0 | Pinned by SwiftTerm for Linux and Windows. Not linked on a Mac |
| h | 1.0.1 | Apache 2.0 | Pinned by swift-png. Not linked on a Mac |
| sparkle | 2.10.1 | MIT | The Mac app bundle (project.yml), not Package.swift |

## Tools, not shipped

`protoc`, `cargo-deny`, `cargo-zigbuild`, `zig`, `xcodegen`, `tmux` (recordings) and the design explorer in `design/explorer` are tools. Nothing of them is in a binary.
