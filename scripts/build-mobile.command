#!/bin/zsh -f
set -euo pipefail
cd "${0:A:h}/.."
export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
./scripts/prepare-core.command
case "$PLATFORM_NAME" in
  iphoneos) target=aarch64-apple-ios ;;
  iphonesimulator) target=aarch64-apple-ios-sim ;;
  *) exit 2 ;;
esac
cargo build --locked --release --manifest-path bridge/Cargo.toml --target "$target"
cp "bridge/target/$target/release/libuclip_mobile.a" "$BUILT_PRODUCTS_DIR/"
