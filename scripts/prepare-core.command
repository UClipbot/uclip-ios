#!/bin/zsh -f
set -euo pipefail
cd "${0:A:h}/.."
revision=9b1409edcd129c4b67f0e3918a6aa944aed4b9cf
dir=".build/mobile-$revision"
[[ -f "$dir/.ready" && "$dir/.ready" -nt scripts/export-mobile.py ]] && exit 0
mkdir -p .build
tmp=$(mktemp -d .build/export.XXXXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
git -C "${UCLIP_REPO:-../uclip}" archive "$revision" Cargo.toml crates/uclip-core crates/uclip-runtime/Cargo.toml crates/uclip-runtime/src/{paths.rs,sync} | tar -xf - -C "$tmp"
sed -i '' 's/^members = .*/members = ["crates\/uclip-core", "crates\/uclip-runtime"]/' "$tmp/Cargo.toml"
python3 scripts/export-mobile.py "$tmp"
touch "$tmp/.ready"
[[ ! -d "$dir" ]] || mv "$dir" "$tmp/previous"
mv "$tmp" "$dir"
rm -rf -- "$dir/previous"
