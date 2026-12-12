# UClip for iOS

A local-first clipboard history app for iPhone and iPad. Save text, links, and still images, then **tap a record to copy it** without leaving the list. Search and copy work offline. Sync is optional.

**Development preview** · iOS 16+ · SwiftUI · Rust · Apple Silicon

[Using UClip](#using-uclip) · [Sync and privacy](#sync-and-privacy) · [Build from source](#build-from-source) · [Testing](#testing) · [Design documents](#design-documents)

## Using UClip

1. **Save something.** Tap **New** to type text or **Paste** to preview clipboard content before saving. From another app, choose **Share → UClip**, confirm the preview, then open UClip to import the staged item.
2. **Find it.** Search by text, URL, or file name. Use the folder button for collections and the filter menu for pinned items, content types, and Trash.
3. **Tap to copy.** The row copies the original text or image and shows a brief confirmation. Desktop file references copy file names only. Paste in the destination app when ready.
4. **Organize it.** Open the row’s **More** menu to view details, edit text, pin, move, or delete. Restore deleted records from Trash before copying them.

The gear opens Settings. The current interface is in Simplified Chinese. This guide uses English names for the controls.

### What the 100-record limit means

History shows **up to 100 active records across all collections**, with pinned items first and newer records first within each group. Trash is separate.

- **Local library** — Adding a record at capacity evicts the oldest unpinned record. If all 100 are pinned, unpin one before adding another.
- **Synced library** — The limit applies to the visible history. Older records can remain in the replica and occupy storage. Falling out of the list never deletes a record on another device.

## Sync and privacy

UClip reads the clipboard through an explicit paste action. Copies stay on the current device by default. You can allow Universal Clipboard separately in Settings.

| Option | How to use it | What it shares |
| --- | --- | --- |
| Desktop UClip | Enable desktop sync, enter the eight-digit code from [UClip desktop](https://github.com/UClipbot/UClip), verify it, and confirm the merge. | Existing and new records can join the desktop group over LAN and configured HTTPS WebDAV. The client supports v5 archives. SFTP is unsupported. |
| iCloud | Enable iCloud sync on devices using the same account. | Records go to the account’s private CloudKit database. This channel does not add the desktop protocol’s end-to-end encryption. |
| Keyboard | Enable the UClip keyboard in iOS and opt in to sharing pinned text in UClip Settings. | The keyboard reads a separate snapshot of up to 25 pinned text entries, each at most 4 KiB. It does not request Full Access. Disabling sharing removes the snapshot. |

**Desktop sync and iCloud use the same library.** Both start disabled. Enabling both can transfer records between your desktop group and iCloud. Sync runs in the foreground. Pull down to refresh or choose **Sync Now** in Settings. Pausing leaves existing local and uploaded copies in place.

## Build from source

> [!IMPORTANT]
> The build requires desktop commit `9b1409edcd129c4b67f0e3918a6aa944aed4b9cf`. At the time of verification, the public desktop `main` branch did not contain this commit. A fresh public clone alone is insufficient. Use a checkout that contains the pinned commit and verify it below before building.

### Prerequisites

- An Apple Silicon Mac with full Xcode, the iOS SDK, and an iOS simulator runtime for UI tests.
- Git, Python 3, and Rust 1.93 or later with Cargo and rustup.
- A local desktop checkout at `../uclip`, or set `UCLIP_REPO` to its absolute path.
- XcodeGen only when changing [project.yml](project.yml). The generated Xcode project is included.

### Quick start

From the directory containing your desktop checkout, clone the iOS project alongside it.

```sh
git clone https://github.com/UClipbot/uclip-ios.git
cd uclip-ios
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export UCLIP_REPO="${UCLIP_REPO:-$PWD/../uclip}"
pin=$(sed -n 's/^revision=//p' scripts/prepare-core.command)
git -C "$UCLIP_REPO" cat-file -e "$pin^{commit}"
```

If the last command fails, check the path and commit availability. Once it succeeds, install the two Rust targets and check the toolchain.

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
./scripts/ios-setup.command check
open UClip.xcodeproj
```

Select the **UClip** scheme and an arm64 iOS simulator, then run the app. The build exports the pinned sources into `.build`, applies the mobile adaptations, and links the Rust static library. It leaves the desktop checkout untouched. For a custom desktop path, launch Xcode from an environment with `UCLIP_REPO` set or supply it as an Xcode build setting.

To compile the app, extensions, and UI tests without signing, run this from the iOS project root.

```sh
xcodebuild -project UClip.xcodeproj -scheme UClip \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .build/Xcode CODE_SIGNING_ALLOWED=NO build-for-testing
```

### Signing and device setup

Choose a signing team for the app and both extensions. Set `APP_ID` to a registered identifier in [project.yml](project.yml), then run `xcodegen generate`. Match the provisioning profiles to the following capabilities.

| Target | Required configuration |
| --- | --- |
| `UClip` | Both App Groups, CloudKit container `iCloud.$(APP_ID)`, local network usage description, and multicast entitlement |
| `UClipShare` | Bundle ID `$(APP_ID).share` and inbox group `group.$(APP_ID)` |
| `UClipKeyboard` | Bundle ID `$(APP_ID).keyboard` and read-only access to `group.$(APP_ID).keyboard` |

Before testing iCloud, verify the `UClipReplica` record type, its `stamp` and `payload` fields, and query indexes in CloudKit Console. Use an isolated account and synthetic records for interoperability tests.

## Testing

Run these commands from the repository root. Each checks a different part of the app.

| Command | Coverage |
| --- | --- |
| `./scripts/test-host.command` | Swift-to-Rust calls, persistence, search, retention, import replay, and replica conflict handling |
| `./scripts/test-sync.command` | Archive, transport, LAN, pairing, and WebDAV protocol tests |
| `./scripts/test-sync.command multicast` | The protocol suite plus two local peers pairing and merging on isolated multicast ports |
| `./scripts/test-ui.command` | Creates a temporary simulator, tests saving, tap-to-copy, Settings, and restart, then removes the simulator |

The initial checks passed seven host test groups, 30 protocol tests, and one multicast pairing test. The unsigned device build and simulator test build also passed. UI execution, signed device pairing, live WebDAV, and iCloud interoperability still need verification. See the [acceptance report](docs/ios/acceptance.md) for the test environment, known Mac pairing issue, and remaining cases.

## Design documents

- [Product design](docs/ios/README.md) covers user workflows, scope, and interaction decisions.
- [Technical design](docs/ios/implementation.md) explains the Swift and Rust boundary, inbox recovery, storage, and sync protocols.
- [Acceptance plan](docs/ios/acceptance.md) lists test cases and recorded results.
- [Engineering guide](AGENTS.md) describes the source layout, generated files, and development workflow.
