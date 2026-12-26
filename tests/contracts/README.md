# Portable editing contract

Start one writable session with source ID 1 and four pages. Replay [page-edits.tsv](page-edits.tsv) in order, skipping lines beginning with `#`. All positions start at zero. A move's destination is the final index. Ignore unused numeric arguments.

Each row gives the operation, the input position, the destination, then the expected focus, revision, ordered page IDs and clockwise quarter turns. IDs identify page instances even when two pages refer to the same original. Undo restores an earlier revision. After an undo, the next new edit takes a fresh revision. Moving a page onto itself leaves the revision unchanged.

The Rust test, Swift binding test, [Windows integration test](../../apps/windows/PreviewOn.Tests/Program.cs) and WebAssembly harness read this same file. A new client should replay it using its public binding before implementing platform-specific drawing. The Wasm test uses four page records in the project's small transfer buffer, so this particular fixture stays within four visible pages.

The browser binding also replays the trace using its real release Wasm allocation and decoding path in [kernel.test.mjs](../../apps/web/tests/kernel.test.mjs). Use `make web-check` to run that suite. The [browser harness](../../apps/web/tests/browser.ts) adds real PDF and image readback, including non-contiguous page order, rotations and crop boxes, link targets, annotations, field values, and byte-preserving no-op output. The test input is synthetic or the bundled four-page document.
