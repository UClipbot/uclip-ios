#!/bin/zsh -f
set -eu
set -o pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
unset DEVELOPER_DIR
mode=${1:-install}
case $mode in
  install|check) ;;
  *) print -u2 '用法：ios-setup.command [check|install]'; exit 2 ;;
esac
[[ $(uname -s) == Darwin && $EUID != 0 ]] || { print -u2 '请在 Mac 上以普通用户运行。'; exit 1; }
sw_vers
df -h / | tail -1
dev=$(xcode-select -p 2>/dev/null || true)
print "当前开发目录 $dev"
if [[ ! -x "$dev/usr/bin/xcodebuild" ]]; then
  dev=/Applications/Xcode.app/Contents/Developer
fi
if [[ ! -x "$dev/usr/bin/xcodebuild" ]]; then
  print '未找到完整的 Xcode。'
  [[ $mode == install ]] || exit 1
  print '请确保已在 App Store 登录 Apple 账户。正在获取 Xcode。'
  if ! command -v mas >/dev/null; then
    if command -v brew >/dev/null; then
      brew install mas || print -u2 '无法安装 mas，将尝试打开 App Store。'
    fi
  fi
  if command -v mas >/dev/null; then
    mas get 497799835 || print -u2 '自动下载未完成。'
  fi
  if [[ ! -x "$dev/usr/bin/xcodebuild" ]]; then
    print -u2 '请在 App Store 完成 Xcode 安装，然后重新运行本脚本。'
    open 'macappstore://apps.apple.com/app/id497799835' || print 'https://apps.apple.com/app/id497799835'
    exit 1
  fi
fi
if [[ $mode == install ]]; then
  if [[ $(xcode-select -p 2>/dev/null || true) != "$dev" ]]; then
    print "将系统开发目录切换到 $dev"
    sudo /usr/bin/xcode-select --switch "$dev"
  fi
  if ! /usr/bin/xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1; then
    print '请阅读并自行决定是否接受 Apple 许可协议。'
    sudo /usr/bin/xcodebuild -license
    sudo /usr/bin/xcodebuild -runFirstLaunch
  fi
fi
export DEVELOPER_DIR="$dev"
xcodebuild -version
xcrun swift --version
has_runtime() {
  xcrun simctl list runtimes | grep -E '^iOS ' | grep -iv unavailable
}
if ! has_runtime; then
  [[ $mode == install ]] || { print -u2 '未检测到可用的 iOS 模拟器运行时。'; exit 1; }
  xcodebuild -downloadPlatform iOS
  has_runtime || { print -u2 '未检测到 iOS 运行时，请检查 Xcode 设置中的 Components。'; exit 1; }
fi
for sdk in iphoneos iphonesimulator; do
  print "$sdk SDK"
  xcrun --sdk "$sdk" --show-sdk-version
done
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
print 'import UIKit
func checkLabel(_ label: UILabel) {}' > "$work/Test.swift"
version=$(xcrun --sdk iphonesimulator --show-sdk-version)
xcrun --sdk iphonesimulator swiftc -typecheck -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
  -target "$(uname -m)-apple-ios${version}-simulator" "$work/Test.swift"
print 'iOS 模拟器 SDK 和 UIKit 类型检查通过。'
