# Planned .NET binding

Mirror the [v1 header](../c/include/previewon.h) using sequential structs,
fixed-width integers (including byte flags), source-generated LibraryImport
and a SafeHandle owning exactly one po_destroy call. Verify ABI version and
struct layouts on ARM64 and x64. Keep caller buffers pinned only during a
synchronous call, never transfer managed memory ownership to Rust.
