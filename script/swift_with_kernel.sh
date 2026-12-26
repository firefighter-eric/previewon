#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
  build|test) action="$1"; shift ;;
  *) echo "usage: $0 build|test [SwiftPM options]" >&2; exit 2 ;;
esac
export MACOSX_DEPLOYMENT_TARGET=14.0
cargo build --offline --locked --release -p previewon-ffi
# SwiftPM cannot infer changes to a static library built by an external
# build system. Include its content in the incremental build signature.
archive=target/release/libpreviewon_ffi.a
fingerprint="$(/usr/bin/shasum -a 256 "$archive" | cut -d ' ' -f 1)"
exec swift "$action" --disable-automatic-resolution -Xswiftc "-DPREVIEWON_RUST_$fingerprint" "$@"
