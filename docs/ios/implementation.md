# UClip iOS technical design

[Scope and status](README.md) · [Acceptance checklist](acceptance.md)

## 1. Source baseline and reuse

Desktop commit `9b1409e` (0.7.1) in `../uclip` is the sole sync baseline. Export core, pairing, transport, and archive sources directly from that commit, excluding uncommitted changes.

| Desktop source | Observed behavior | iOS integration |
| --- | --- | --- |
| `crates/uclip-core/src/storage.rs`, `history.rs` | SQLite schema 28, text, RGBA, file references, 25 records per default page | The core opens and migrates the database. Swift never writes tables directly. |
| `crates/uclip-core/src/contracts.rs`, `service.rs` | Lists, records, and settings have independent revisions. | Preserve exact strings across languages. Avoid floating-point conversion. |
| `crates/uclip-core/src/replica.rs` | ReplicaStamp, ReplicaBody, FileTicket, join transactions, and conflict resolution | Preserve every field. The core compares and applies versions and creates tombstones. |
| `crates/uclip-runtime/src/sync/{lan,pairing,wire,transport,archive}.rs` | LAN v4, pairing v1, archive MANIFEST_VERSION 5 | Extract shared modules and verify them against desktop fixtures. |
| `docs/dav-inline64-design.md` | Short-text packing follows the v5 manifest and PACK_VERSION 1 in archive.rs. | Verify deployed versions directly. Stop reads and writes on unknown formats and preserve the library. |

### Proposed module layout

```text
UClipApp / SwiftUI — MainActor views, navigation, privacy cover
  ├─ ClipboardAdapter / UIKit — system paste and copy
  ├─ InboxImporter actor — read App Group/Inbox
  ├─ HistoryClient actor — Swift bindings — uclip-mobile-bridge — uclip-core
  └─ SyncCoordinator actor — shared Rust sync modules — same CoreService
UClipShare / Share Extension — InboxWriter — App Group/Inbox
```

The app's private Application Support directory holds the database, write-ahead log, backups, and import receipts. The share extension can access only its shared inbox. Keep the full library and sync keys private. Confirm App Group identifiers with the signing team and avoid hard-coded personal identifiers. [Apple App Groups](https://developer.apple.com/documentation/xcode/configuring-app-groups) provide shared containers. Use [UIPasteControl](https://developer.apple.com/documentation/uikit/uipastecontrol) for user-initiated paste and the `localOnly` option on UIPasteboard for copying.

The original binding proposal used UniFFI to expose a small asynchronous interface. It would package static libraries for `aarch64-apple-ios` and `aarch64-apple-ios-sim` with generated Swift bindings, headers, and module maps in an XCFramework. The first validation covers open, create, page, and close. Section 5 records the binding choice for the first release.

The full desktop runtime depends on native clipboard access, blocking networking, and ssh2. Isolate transport, wire, pairing, archive, and DAV. Provide interfaces for credentials, transport, cancellation, and clocks. Evaluate SFTP as a separate build feature. Rust callbacks pass values only and never retain SwiftUI objects across threads. Share one CoreService per process. Cancel tasks and await shutdown when possible. Correctness must survive termination without a callback.

## 2. Read and write contracts

The bridge encapsulates Rust types. The UI never constructs replica objects. These proposed mobile calls map to core operations as follows.

| Mobile call | Core operation and result | Failure handling |
| --- | --- | --- |
| `page(filter, offset, listRevision?)` | `history_window` or `search_history` returns `HistoryPage(items,total,revision)`. | Discard superseded queries. Reload page one on stale revisions. |
| `detail(id, itemRevision)` | Verify the selected version and load details. Fetch thumbnails or originals on demand. | Prompt for refresh when content changes. Never copy a thumbnail. |
| `create(payload, collectionID?)` | `create_clip_version` returns a ClipVersion. | Disable repeat submissions. Keep the editor open on failure. |
| `edit(clipVersion, content)` | Call `edit_clip` and reread details on success. | Preserve the draft on conflict and prevent automatic overwrites. |
| Pin, move, trash, restore | Pass the item's `expectedRevision` to `change_clip_pin`, `transfer_clip`, or `change_clip_deletion`. | Restore controls from a fresh snapshot on failure. Recheck versions before restoring. |
| `copy(id, listRevision)` | Call `read_clips_at_revision([id], revision)`, write to the system clipboard, then call `mark_used`. | Refresh after a list change. Require confirmation again if the selected content changed. |
| `importOnce(eventID, digest, payload)` | A core transaction identifies a replay or creates the record. | Quarantine mismatched digests for the same ID. Never overwrite. |
| `prepareJoin` and `confirmJoin` | `prepare_join` creates a temporary preview. Confirmation starts the join transaction. | Keep group keys and server passwords out of Swift view state. |

### Pagination

Start with `offset=0`, `count=None`, and `expectedRevision=None`. For a response with 25 items, `total=63`, and `revision="42"`, request the next page with `offset=25`, `count=25`, and `expectedRevision="42"`. If `mark_used` advances the list to revision `"43"`, discard the old page, reload, and restore the visible position by stable ID. For continuous changes, retain the current list and show an update indicator. Bound automatic retries.

An empty collection filter includes all collections. Trash clears `collectionID` and disables `pinnedOnly`. Regex search defaults to off. Convert UTF-16 highlight ranges from the core and fall back to plain text if a range is invalid.

### Content limits

Measure text in UTF-8 bytes, from one byte through 4 MiB. Inspect image headers before decoding. Check dimensions without overflow, allow at most 8,388,608 pixels, and require exactly width × height × 4 RGBA bytes. Correct orientation before encoding. Resize as needed, decode one image at a time, and release buffers on cancellation. Keep only summaries and thumbnails in lists. Key caches by ID, revision, and target size. Clear them under memory pressure.

The core enforces distinct limits of 30,000 records per tab, 128 MiB of local payload before enrollment, 2 GiB of shared payload, and 25,000 sync entities. The sync entity limit does not determine how many new records can be created.

## 3. Share inbox and recovery

1. Create a private staging directory named with a random UUID in the shared container. Accept copies of host data and finish copying before the file provider callback returns. Store URLs as strings. Check image metadata and produce a single-frame PNG without location metadata. The proposed staging limit is 40 MiB. Count bytes and check free space during writes.
2. Use the fixed names `payload` and `manifest.json`. The proposed manifest includes `format=1`, `eventID`, `kind`, `byteCount`, `sha256`, and `createdAt`. Reject arbitrary paths, symbolic links, unknown formats, and mismatched lengths. Rename the directory from `staging` to `ready` on the same volume before reporting success. On cancellation, remove only the extension's own temporary directory.
3. Scan `ready` at launch after first unlock, on foreground entry, and on manual refresh. One importer processes entries serially by creation time and UUID. Verify size, digest, and actual type before extraction and recheck core limits. Quarantine damaged entries and suggest deletion or sharing again. Leave recoverable failures such as device lock or insufficient space in `ready`.
4. The proposed local receipt table is `import_receipts(event_id PRIMARY KEY, digest, clip_id, committed_at)`. Assign a schema version through migration. Reuse core creation, collection, quota, history revision, and replica updates. Write the receipt in **the same SQLite transaction** as the record. A separate receipt write after `create_clip_version` commits leaves a crash window. Keep receipts local and independent of history deletion so replay cannot resurrect a deleted item.
5. Remove the ready directory after commit. If the process crashes between commit and cleanup, a matching event ID and digest allow cleanup alone. Distinct shares receive distinct IDs even for identical content. Expire receipts only after the source directory is gone and the retention period has elapsed. Before replacing a library, pause imports and drain or explicitly preserve pending entries to keep the old queue separate from the new group.

## 4. Sync, pairing, and credentials

### Pairing

Explain local network access when the user chooses to join a group. The desktop generates a single-use eight-digit code valid for 120 seconds. Preserve leading zeros by handling it as a string. Reuse SPAKE2 in `pairing.rs` and the transport in `wire.rs`. Limit previews to redacted server details, verification status, and available history policies. Discard temporary state on cancellation or timeout. Never log a pairing code.

Discovery uses IPv4 multicast at `239.255.79.67` on ports 41764 and 24764. Configure `NSLocalNetworkUsageDescription`. Check signing and device permissions against [Apple TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) and the [multicast entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.multicast). Automatic discovery depends on multicast support. Unpaired users retain local access. Devices with valid remote configuration may use DAV. Manual addressing requires matching desktop protocol support.

| Join policy | Disclosure | Preconditions |
| --- | --- | --- |
| Merge | Existing local records may enter the shared group. | Confirm the upload scope. After partial failure, continue from the actual enrollment state. |
| Replace | Existing history will be replaced. | Keep hidden initially. Verify backups, restoration, and low-space rollback. Cleanup of the old library must never publish shared tombstones. |
| NewRecords | The desktop core defines this mode. | Keep hidden until edits to preexisting local records, historical downloads, and rejoining have been tested. |

### Credential lifecycle

The desktop profile contains sensitive data. The proposed mobile SecretStore keeps group keys and server credentials in the device-only Keychain, available while unlocked. The database holds opaque references and nonsensitive configuration. Write each new Keychain item before committing its reference. Clean up orphaned items after failure. Reconcile committed references after a crash and retain valid prior credentials. Pause sync while locked. Never overwrite settings because a credential was temporarily inaccessible. Apply file protection to history, backups, and queues. Exclude unnecessary cloud backups. Log only error categories, durations, and counts.

### Scheduling

Import the local inbox on launch and foreground entry. Coalesce foreground triggers, manual refreshes, and local writes into one task per group. Mark new requests as pending during a run and check again on completion. Exchange LAN inventories, fetch and apply entries selected by `needs_replica_entry`, then check the verified DAV index for missing data. Upload objects before manifests. Only successful rounds advance the success timestamp. Use configured DAV directly when LAN is unavailable.

Stop discovery and new requests in the background. Allow the current transaction to finish. On resume, recompute differences from committed inventory. The proposed foreground retry delays are 5, 15, and 60 seconds for network loss. Wait for user action on authentication errors, unsupported formats, or capacity failures. Track LAN and DAV independently and identify the failed channel after partial success.

### Conflict resolution

For each ReplicaId, use `ReplicaStamp.compare_version`. Permanent clip deletion takes precedence. Otherwise compare `changed_at`, the sum of vector counters, then `writer`, `counter`, `removed`, and `clock`. Trashed records still have bodies. Use UI revisions only for local concurrency checks. Preserve FileTicket and unknown device origins. Desktop paths are never local iOS paths. Abort publication on an unsupported object format to avoid rewriting an incomplete manifest.

## 5. First-release decisions and source verification

On 2026-12-12 the `source/uclip/` manifest contained no separate specification named for iOS, iPhone, or mobile in English or Chinese after excluding `snapshots/`. The full ETags below match independently computed SHA-256 digests after removing the surrounding quotes. They document desktop behavior and provide no upload baseline for the local iOS design.

| Source | ETag | Implication for iOS |
| --- | --- | --- |
| docs/architecture.md | `"5ca666790b405f735ad5008b8dd7932173c9a81d672ef210a7d871a962536951"` | Reuse core persistence. Keep system interactions in Swift. |
| docs/behavior.md | `"e9dcde83f8406d9cda1a4c6f7462f77432533619e9d70e801177c4155a64e357"` | Explicit saves use manual creation. Identical content may have distinct IDs. The document lists permanent deletion as pending. The local core provides purge_trash, exposed only through single-item confirmation in Trash. |
| docs/sync-review.md | `"0a62fcb70dfe51c689bfe9b47df0c08c770fd5140c5a8abcdd029577e6a6934d"` | Historical reviews cannot establish deployed versions. Verify with fixtures on both sides. |

### Build and module boundaries

The first release targets iOS 16, SwiftUI, and arm64. Generate the Xcode project from `project.yml`. Build scripts export core and sync sources from desktop commit `9b1409edcd129c4b67f0e3918a6aa944aed4b9cf`. A static library with a C ABI reduces binding-generation dependencies. A Swift actor serializes core calls. Rust owns one Tokio runtime and CoreService. Requests and responses use NUL-terminated UTF-8 JSON. Free each response exactly once with its matching release function. Display structured core error messages without logging raw requests. If opening fails, show a retry screen and preserve the database.

### View state and transactions

1. On cold launch, create a protected private directory and open the database before displaying history. Refresh collections from core snapshots. Share one instance across screens. Cover all content in the background, including modal editors.
2. The query key includes text, collection, pin status, type, and Trash. Cancel superseded tasks and recheck cancellation before updating the list. Reuse the first page's revision on subsequent pages. Restart once on conflict. Undo with the new revision returned by deletion. Permanent deletion also requires the Trash list revision.
3. Keep the original revision and a separate draft in the editor. Serialize saves, refresh after success, and allow Save as New after conflicts. Copy the full payload at the selected list revision. Record usage separately after writing to the clipboard. Extract only file names from desktop paths. Encode RGBA in Base64 to avoid JSON arrays of individual bytes.
4. Validate sharing and sync separately. Retain local mode while transaction receipts, signing permissions, and protocol fixtures are pending. Report import or sync success only when confirmed. Separate host contract tests, simulator UI tests, and physical device permission checks.

## 6. Mobile implementation details

### Storage and the 100-record limit

The app uses its own `mobile.sqlite`. Mobile schema 29 extends desktop schema 28 with the `mobile_history` view and `import_receipts` table. Never overwrite a desktop database with this file. The view selects the first 100 records in stable order by pin status, capture time, sequence, and ID before applying search, collection, and type filters.

Before enrollment, creation evicts unpinned records outside the window in the same transaction. Restoring at capacity returns an error. After enrollment, the view limits active history while older records may remain on disk and participate in sync. Deletion and restoration remain explicit user actions. The UI assembles the window in pages of 25 and retries once on revision change. Tapping a row reads the full payload at the current list revision and preserves filters after copying.

### Access across the three processes

The main app owns the private database. App Group `group.$(APP_ID)` holds staged files. The manifest stores SHA-256 in `digest`. Receipts store only event ID and digest and commit with record creation. Process the queue at launch, on foreground entry, and on pull-to-refresh. Clean up matching replays and quarantine corrupt content. Receipts currently have no automatic expiration.

The separate group `group.$(APP_ID).keyboard` holds only the optional `Pinned.json` snapshot with complete file protection. The main app rebuilds it when history or the setting changes. The keyboard reads it on appearance without requesting full access. See [Apple's keyboard access documentation](https://developer.apple.com/documentation/uikit/configuring-open-access-for-a-custom-keyboard).

### Implemented sync scope

- Desktop sync uses the pinned SyncService. Verify the eight-digit code, then ask for explicit Merge confirmation. Support LAN and HTTPS WebDAV. Reject SFTP configurations. The database stores a random reference to the desktop credentials held in the iOS Keychain. The UI supports pausing. Leaving a group, cleaning stale references, and replacing the library remain pending.
- iCloud stores `UClipReplica` records in a private CloudKit database. Record names combine type and stable ID. The `stamp` field holds a Base64-encoded MessagePack version and `payload` holds a CKAsset. Page through versions and apply collections before clips. Upload with `ifServerRecordUnchanged`. On conflict, stop the round and fetch again next time. Permanent deletion publishes a tombstone. Bind the account identifier at first use and stop on account changes. Before deployment, confirm record types, fields, and query indexes in CloudKit Console. This channel uses private iCloud storage without the desktop protocol's additional end-to-end encryption.
- Attempt foreground refresh every 30 seconds. The desktop service runs its own LAN and remote cycles. Manual refresh triggers configured WebDAV. Backgrounding cancels subsequent CloudKit operations and stops the desktop service. Enabling both channels merges data. Pausing retains local and uploaded copies.

UniFFI, Replace, interactive resizing, per-channel backoff, and receipt expiration remain proposals. The current app asks users to resize oversized images first. See the acceptance plan for outstanding verification.

### Current pairing and transport

The exported `uclip-runtime` uses SyncService from `sync/mod.rs` with `sync/pairing.rs`, `wire.rs`, `lan.rs`, `transport.rs`, `dav.rs`, and `archive.rs`. Mobile adaptations in `scripts/export-mobile.py` enable UDP port reuse on Apple platforms and restore blocking mode on accepted TCP sockets. They preserve upstream handshakes, read and write timeouts, and version checks. Production discovery ports remain unchanged. Tests use separate ports to avoid interference with a running desktop instance. WebDAV accepts only v5 archives with no legacy fallback or migration path.
