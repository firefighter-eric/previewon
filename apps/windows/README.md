# PreviewOn for Windows — reserved

Planned native client: C# + WinUI 3 + Windows App SDK. Place the solution
and MSIX project here when a Windows build host is available. Build
`previewon-ffi` with the matching MSVC target and package its DLL per CPU.
Use the [C contract](../../bindings/c/include/previewon.h) via
[LibraryImport and SafeHandle](../../bindings/dotnet/README.md).
Keep file associations, native menus, accessibility, drawing and printing
on Windows. The kernel decides page identity, order and edits. No Windows
SDK, generated solution or downloadable runtime is required for Mac builds.
