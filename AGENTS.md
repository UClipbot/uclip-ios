# UClip iOS engineering guide

## Project layout and build

Open `UClip.xcodeproj` and select the `UClip` scheme. The SwiftUI app lives in `App`, the share extension in `Share`, and the keyboard in `Keyboard`. `Shared` contains the inbox protocol and media handling. Edit `project.yml` for target or signing changes, then run `xcodegen generate`. Keep generated property lists under XcodeGen's control.

Install Xcode, Rust, and the `aarch64-apple-ios` and `aarch64-apple-ios-sim` targets. `scripts/prepare-core.command` exports a pinned commit from `UCLIP_REPO` (default `../uclip`) without changing that checkout. The repository must contain the pinned commit. `scripts/export-mobile.py` applies mobile adaptations inside `.build`. When updating the pin, update `bridge/Cargo.toml` and review the adaptations. Leave the build cache untouched.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./scripts/test-host.command
./scripts/test-sync.command multicast
xcodebuild -project UClip.xcodeproj -scheme UClip -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/Xcode CODE_SIGNING_ALLOWED=NO build-for-testing
xcodebuild -project UClip.xcodeproj -scheme UClip -destination 'generic/platform=iOS' -derivedDataPath .build/Device CODE_SIGNING_ALLOWED=NO build
./scripts/test-ui.command
```

Host tests use temporary directories. The UI test script creates a dedicated simulator and removes it afterward. Device signing must cover the app, both extensions, both App Groups, CloudKit, and multicast. Verify interoperability separately on signed devices.

- Read the [product flows and scope](docs/ios/README.md) first. Distinguish confirmed requirements from proposals.
- For storage, sharing, or sync changes, consult the [technical design](docs/ios/implementation.md). Check the observed versions against the actual dependency commit.
- Select relevant cases from the [acceptance plan](docs/ios/acceptance.md). Record results and reasons for skipped tests. Keep scope, behavior, and acceptance criteria consistent across the three documents.

## Remote documentation

Use `$project-docs` to read current UClip documentation. Run these commands from the project root.

```sh
reader="${CODEX_HOME:-$HOME/.codex}/skills/project-docs/scripts/docs.py"
python3 "$reader" uclip | grep -v '^snapshots/'
python3 "$reader" uclip docs/architecture.md
```

Treat the project documentation service as the requirements source. Mark local proposals as pending confirmation when the manifest has no corresponding iOS source. Follow the reconciliation procedure in the product design to record paths, ETags, and SHA-256 digests. Keep independent versions separate until they share a baseline. Never upload a draft as a copy of the remote document.

The skill reads `~/.config/project-docs/api-token` for the current user. The standalone `./scripts/docs-check.command` uses `api-read-token` or `PROJECT_DOCS_TOKEN`. Use documentation credentials only for reading. Keep them out of the repository, logs, and app configuration.

## Development and verification

- Run `./scripts/ios-setup.command check` from the root to check Xcode, simulator runtimes, SDKs, and UIKit type checking. Omitting the argument starts installation.
- After script changes, run `zsh -n scripts/ios-setup.command` and `zsh -n scripts/docs-check.command`, then exercise the affected behavior.
- Keep offline creation, search, and copying independent of pairing and network access. Test recovery separately for staging, database import, and sync.
- Reuse the Rust core for migration and conflict resolution. Preserve revision strings exactly. Treat `../uclip` as a read-only reference. Use isolated groups and synthetic data for cross-device tests.
