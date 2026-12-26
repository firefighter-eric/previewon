# PreviewOn .NET binding

[Session.cs](Session.cs) wraps [C ABI v1](../c/include/previewon.h) with source-generated LibraryImport calls and a single owning SafeHandle. The managed API uses sequential fixed-width records, checks structure sizes on first use and copies borrowed text and point data before returning. Each session belongs to one serialized caller. Workers receive immutable snapshots and use the stateless raster and duplicate-review functions.

Build the matching MSVC DLL and run the [Windows integration tests](../../apps/windows/PreviewOn.Tests/Program.cs) with `./script/windows.ps1 -Arch x64 -SelfTest`. The tests replay the shared page-edit contract and exercise the ABI's field, mark, style, error and lifetime semantics. ARM64 requires a separate native test run.
