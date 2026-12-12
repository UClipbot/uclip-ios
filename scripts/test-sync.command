#!/bin/zsh -f
set -euo pipefail
cd "${0:A:h}/.."
./scripts/prepare-core.command
revision=$(sed -n 's/^revision=//p' scripts/prepare-core.command)
manifest=".build/mobile-$revision/Cargo.toml"
export CARGO_TARGET_DIR="$PWD/.build/protocol-target"
cargo test --manifest-path "$manifest" -p uclip-runtime --lib -- \
  sync::archive:: sync::transport:: sync::lan::paste_order sync::pairing:: sync::dav::
if [[ ${1:-} == multicast ]]; then
  cargo test --manifest-path "$manifest" -p uclip-runtime --lib -- --ignored --test-threads=1 \
    sync::tests::short_lan_pairing_webdav_merge
fi
