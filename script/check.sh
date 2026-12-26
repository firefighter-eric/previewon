#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0
cargo fmt --all -- --check
cargo clippy --workspace --offline --locked --all-targets -- -D warnings
cargo test --workspace --offline --locked
if [[ "$(uname -s)" == Darwin ]]; then
  if xcrun --find swift-format >/dev/null 2>&1; then
    xcrun swift-format lint --strict --recursive apps/macos/Sources apps/macos/Tests \
      apps/macos/Entry bindings/swift script Package.swift
  fi
  cargo build --offline --locked --release -p previewon-ffi
  cc -std=c11 -Wall -Wextra -Werror -Ibindings/c/include bindings/c/tests/smoke.c \
    target/release/libpreviewon_ffi.a -o target/release/c-smoke
  target/release/c-smoke
  ./script/swift_with_kernel.sh test
fi
if command -v node >/dev/null && command -v rustup >/dev/null && rustup target list --installed | grep -qx wasm32-unknown-unknown; then
  cargo build --offline --locked -p previewon-ffi --target wasm32-unknown-unknown
  node bindings/wasm/smoke.mjs
else
  echo "Wasm smoke check skipped (Node or wasm32-unknown-unknown unavailable)"
fi
