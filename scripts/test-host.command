#!/bin/zsh -f
set -euo pipefail
cd "${0:A:h}/.."
./scripts/prepare-core.command
cargo build --locked --manifest-path bridge/Cargo.toml
mkdir -p .build
xcrun swiftc -import-objc-header App/Bridge.h App/History.swift Shared/Inbox.swift Tests/Contract.swift \
  bridge/target/debug/libuclip_mobile.a -framework Security -framework CoreFoundation -o .build/contract
.build/contract
