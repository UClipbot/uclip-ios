#!/bin/zsh -f
set -euo pipefail
cd "${0:A:h}/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
runtime=$(xcrun simctl list runtimes -j | python3 -c 'import sys,json
choices=[r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and ".iOS-" in r["identifier"]]
if not choices: sys.exit("未安装 iOS 模拟器运行时。")
print(max(choices,key=lambda r:tuple(map(int,r["version"].split("."))))["identifier"])')
device=$(xcrun simctl create "UClip UI $$" com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro "$runtime")
cleanup_test_device() {
  xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
  xcrun simctl delete "$device"
}
trap cleanup_test_device EXIT
xcodebuild -project UClip.xcodeproj -scheme UClip -destination "platform=iOS Simulator,id=$device" \
    -derivedDataPath .build/Xcode -parallel-testing-enabled NO test
