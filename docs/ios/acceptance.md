# UClip iOS implementation and acceptance

[Product workflows](README.md) · [Technical design](implementation.md)

This plan tracks proposed tests and observed results separately. Record host contract tests independently from tests that actually run on iOS.

## Implementation sequence

| Stage | Dependencies | Deliverables | Exit criteria |
| --- | --- | --- | --- |
| 0. Requirements | Source documents and deployed versions | Map decisions and differences to source sections. Confirm platform, repository, and sync scope. | Trace every first-release feature to a source or flag it as a proposal. |
| 1. Project validation | Full Xcode, both Rust targets, signing capabilities | Minimal SwiftUI app, Swift bindings, shared core, and separate device checks for multicast and App Groups | Create offline, restart, and read back on a simulator and device. Record signing and network permission results. |
| 2. Local history | Stage 1 | History, search, details, copy, editing, collections, and Trash | Pass L01–L07. All local actions work offline. |
| 3. Share extension | Stages 1–2 and database migration | Shared container, staging, recovery, quarantine, and cleanup | Pass I01–I04. Recover from termination on either side of a commit. |
| 4. Cross-device sync | Stages 1–2 and pinned protocol fixtures | Credentials, pairing, LAN, DAV, and status UI | Pass S01–S07. Both directions converge in an isolated group using synthetic data. |
| 5. Release validation | Stages 3–4 | Permission explanations, low-storage handling, accessibility, performance, and regression reports | Pass P01–P04. Unsupported channels and operations never report success. |

Run `./scripts/ios-setup.command check` for a basic toolchain check. Verify Rust targets, binding versions, App Groups, provisioning profiles, and device multicast support separately. Cross-device behavior and permissions require physical devices.

## Acceptance cases

Use an isolated sandbox and temporary sync group. Seed a **Work** collection, at least 63 text records, an image with orientation metadata, and a desktop file reference. Record client commit, OS version, device model, channel, input size, expected behavior, and actual results. Never use real clipboard contents, pairing codes, or passwords as fixtures.

| ID | Action or fault | Expected result |
| --- | --- | --- |
| L01 | Launch for the first time in airplane mode, background the app, and return. | No automatic clipboard read, network prompt, or pairing requirement. |
| L02 | Save text containing Chinese characters, emoji, combining marks, surrounding spaces, and CRLF. Restart and copy. | Bytes match exactly and success appears once. |
| L03 | Submit empty text, exactly 4 MiB, and 4 MiB plus one byte. | Accept only the boundary value. Never truncate. |
| L04 | Import 4096 × 2048, 4097 × 2048, and corrupt images. | Respect orientation for the first. Require consent before resizing the second. A corrupt image creates no empty record. |
| L05 | Page through 63 records. Insert an item before page two and switch queries and collections rapidly. | Discard stale pages. Stable results contain each ID once. Highlights preserve emoji. |
| L06 | Pin, move, delete, undo, delete again, and restore. | Collection, pin state, and counts stay consistent. A stale undo requests a refresh. |
| L07 | Change or permanently delete a record on a second device while editing it locally. | Preserve the draft, prevent stale overwrites, and assign a new ID on Save as New. |
| I01 | Share one Safari item with URL and plain-text representations. Share the same URL again. | Each confirmation creates one event regardless of representation count. |
| I02 | Terminate before the directory rename, during import, and after commit but before cleanup. | Incomplete directories stay hidden. Each published event produces exactly one record. |
| I03 | Alter a digest, truncate an image, forge a path, or reuse an event ID with different content. | Reject bad items, continue other imports, and never read outside the container. |
| I04 | Exhaust storage during sharing, free space, and retry. Separately start import while locked. | Failed writes never report success. Staged items survive and processing resumes after unlock. |
| S01 | Use two devices or a device and desktop on one network. Deny then allow local networking. Try a build without multicast entitlement. | Explain failures and preserve local functions. With permission, discover peers or report a clear timeout. |
| S02 | Test a valid code with leading zeros, expiry, a wrong code, reuse, and preview cancellation. | Join only after valid confirmation. Failures preserve the library and expose no credentials. |
| S03 | Edit offline on the phone and permanently delete the same ID on desktop. Test both reconnection orders. | Permanent deletion wins on both devices. Stale records stay deleted. |
| S04 | Receive a record over LAN while DAV holds the same version, then disable LAN. | Import once. DAV fills remaining gaps. Show status per channel. |
| S05 | Disconnect after object upload but before manifest publication. Restart and sync again. | Report an incomplete round. Recompute differences and converge without duplicates. |
| S06 | Inject an unknown archive version, invalid credentials, corrupt ciphertext, and insufficient capacity. | Preserve the remote index and local library. Explain how to resolve each failure. |
| S07 | Receive a desktop file reference while its source is offline. Change other records and sync. | Show file names, disable original-file actions, and preserve the FileTicket. |
| P01 | Record the app switcher and inspect logs, temporary directories, and extension containers. | No exposed content snapshots, tokens, passwords, or pairing codes. Extensions cannot read the full library. |
| P02 | Use VoiceOver, maximum Dynamic Type, and dark mode. Create and copy one-handed. | Controls remain reachable, labels stay visible, and errors are announced. |
| P03 | Load 10,000 short texts on a low-memory device, search repeatedly, and scroll images. | Record load and query P50/P95, peak memory, dropped frames, and cache eviction. |
| P04 | Interrupt a database migration, retry from the original database, then open a newer schema. | Committed data remains readable. Reject downgrade writes explicitly. Never rebuild silently. |

## Evidence for release

- On the lowest supported device, target an offline first-screen P95 of at most one second and a plain-text search P95 of at most 500 ms after typing stops, including debounce. Run each case 30 times in Release. Separate cold and warm starts. Investigate database, bridge, and rendering costs if targets are missed.
- Pin the desktop and protocol versions and synthetic fixtures. Compare sorted entity IDs, versions, and deletion states on each side. Local revision numbers may differ.
- Before enabling Replace, test backup failure, restore, and power loss during restore. For NewRecords, test both directions with preexisting local records, older remote history, and edits after joining. Keep each option hidden until its cases pass.

## Additional mobile cases

- **F01** Tap text and image rows. Check clipboard contents, success feedback, and continued list visibility. Opening the trailing menu must leave the clipboard unchanged. Open Settings with the gear and verify that filters survive navigation.
- **F02** Share from another app, then check import and receipts on launch. The extension cannot read the main database.
- **R01** Create 101 records and pin the oldest. Verify that 100 remain, the second oldest was evicted, and search and collection counts agree. When all entries are pinned, adding another reports a capacity error.
- **C01** Use two devices on the same iCloud account. Create, edit offline, reconnect, and permanently delete. With both channels enabled, count each identity once and verify that eviction never propagates a permanent deletion to desktop. Stop uploads after an account change or permission revocation.

## Initial verification on 2026-12-12

The test host used Apple Silicon, macOS 27.0.1, Xcode 27.2, and desktop dependency `9b1409e`. Tests used temporary directories, synthetic records, and temporary groups.

| Check | Result and scope |
| --- | --- |
| `./scripts/test-host.command` | Seven groups passed. Coverage included Swift-to-Rust calls, restart and byte-exact readback, edit conflicts, collections, Trash, search pagination, the 4 MiB boundary, RGBA, eviction at 101 records, fully pinned capacity, restore at capacity, receipt replay, digest corruption, duplicate delivery across two databases, and permanent deletion. |
| `./scripts/test-sync.command multicast` | 30 archive, transport, LAN, pairing, and DAV tests passed. One additional multicast test passed with two peers in the same process on isolated ports. It covered wrong-code rejection, single-use pairing, merge, two-way transfer, and reopening. WebDAV used a fixture configuration without live storage. |
| Xcode | Unsigned arm64 device build and simulator build-for-testing passed. The app embedded both extensions. UI tests compiled. Execution was pending while the simulator runtime downloaded. |

The default discovery ports were occupied, so tests used ports 54761 and 54762. On Darwin, accepted connections inherited nonblocking mode and the handshake failed. The mobile build explicitly restores blocking reads and writes while preserving upstream timeouts. The same pairing flow passed after the change. The sibling desktop repository remained untouched. The [proposed desktop patch](desktop-darwin.patch) passed `git apply --check`. It has yet to be applied or built independently on desktop. Unpatched Mac hosts may still fail to pair.

Outstanding checks include signing and multicast entitlements, physical iPhone-to-desktop pairing, live WebDAV and iCloud, keyboard switching, share hosts, background privacy, device performance, and accessibility. Build results alone do not establish runtime behavior.
