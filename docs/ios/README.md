# UClip for iOS — first release design

2026-12-12 · [Technical design](implementation.md) · [Implementation and acceptance](acceptance.md)

This design is for product, design, Swift, and Rust teams building the iPhone client. The project documentation service remains the requirements source. Section 5 of the technical design records the desktop architecture, behavior, and sync review documents consulted. The manifest contained no separate iOS specification. This independent design has no shared baseline with the service. Do not upload it as a server copy.

## Core workflows

Select text in Safari, choose **Share → UClip**, preview the selection, and tap **Save**. The extension confirms that the item is staged and asks you to open UClip to import it. Open UClip, search for a few words in the first page of history, and tap the record to copy the original text. Return to the chat app and paste. A paired desktop can find the same record after the next successful sync. Local use requires neither pairing nor local network permission.

To retrieve desktop content, open UClip and wait for foreground sync or pull to refresh. Tap an image to copy it, or use **More** to view it at full size. For a desktop file, show its name and source. Until the original is available, disable **Open** and **Copy File** and label the available action **Copy Name**.

## Confirmed mobile requirements

- Use one main window. Tapping a record copies its contents and leaves the list visible. Briefly show **Copied** after success. The trailing menu handles its own taps.
- Keep 100 active records across all collections. Pinned records come first, then newer records within each group. Trash is separate. Before enrollment, evict excess unpinned records. If all slots are pinned, ask the user to unpin one. After enrollment, limit the visible history to 100 and retain the full replica so local eviction cannot delete records on other devices. The database may contain more than 100 records.
- Support desktop UClip and iCloud devices on the same account. Both channels start disabled and require separate consent. Explain that enabling both transfers content between them through one library. Sync in the foreground, pause in the background, and report status separately.
- Enable keyboard sharing separately in Settings. Offer up to 25 pinned text entries of at most 4 KiB each. Insert only on tap, never read the typing context, and remove the shared snapshot when disabled.

## Scope and open decisions

| Area | Working assumption | Decisions affected |
| --- | --- | --- |
| Devices | SwiftUI, iOS 16 or later, iPhone first, adaptive width on iPad | Minimum OS, navigation, test devices, packaging |
| Input | Manual entry, system paste control, and share extension. Accept one text selection, URL, or still image at a time. | Design permissions and interactions separately for Shortcuts or batch imports. |
| Retrieval | Search, details, and copy in the app. No continuous monitoring or simulated keystrokes across apps. | The optional keyboard reads a separate snapshot of short pinned texts. |
| Organization | Pin, move, edit text, and use Trash one item at a time. | Defer multiple selection, regex search, and batch deduplication. |
| Sync | Verify two-way desktop interoperability before rolling out foreground LAN and HTTPS WebDAV. | Confirm deployed protocols, joining behavior, and priorities for SFTP and file transfers. |
| Repository | Maintain an independent iOS project with read-only access to the sibling desktop core. | Pin dependencies, signing team, and App Groups before release. |

## Screens and actions

History occupies the main window. Collections opens at the top left. Filters and Settings sit at the top right. Use sheets for details, editing, and creation. Restore filters, scroll position, and keyboard state on return. The share extension completes confirmation inside the host app.

```text
Collections        History         Filter  Settings
[ Search text, URLs, or file names                ]
[ Paste ]                                   [ New ]
2 records · Tap to copy
---------------------------------------------------
Pin   API change log...                          ...
      Work
      Image                                      ...
```

| Screen | Primary actions | Boundaries and feedback |
| --- | --- | --- |
| First launch | Show empty history, Paste, New Text, and sharing instructions. | Avoid automatic clipboard reads, network prompts, and mandatory sign-in. |
| History | Tap to copy full text or an image. Use More for details, editing, pinning, moving, and deleting. | Omit unknown sources. Offer Clear Filters for empty searches. Keep local actions available during sync failures. |
| Search | Query about 200 ms after typing stops. Combine type and collection filters. | Keep old results until the new first page arrives. Cancel superseded queries. An empty query returns to browsing. |
| New | Open the editor or import through the system paste control. Preview content, size, and destination. | Confirm before discarding changes. Reject empty text and preserve whitespace and newlines. |
| Share extension | Select one representation of one host item and stage it in the inbox. | Explain limits for multiple items, files, and animations. Keep the confirmation screen open for retries after write failures. |
| Details | Select full text, zoom images, inspect source and time, copy, or edit text. | List previews are summaries. Copy the original and report only the clipboard write. |
| Collections | Show names and counts. Create, rename, browse, move, or remove a record from a collection. | Moving preserves pin state. Surface duplicate-name errors from the core. Collection deletion is outside the first release. |
| Trash | Browse deleted records, restore, or permanently delete. | Offer Undo after a normal deletion. Explain the irreversible effect on synced devices before permanent deletion. |
| Sync settings | Join an existing group or inspect devices, channels, last success, usage, and Sync Now. | Distinguish local saves, pending sync, partial completion, and failure. Network errors leave local saves intact. |
| Privacy | Default to local copying. Offer Universal Clipboard and explain staging and sync. | Cover content and searches in the background. Restore after unlock. Retention on leaving a group remains open. |

### Interaction details

- Save the original URL without fetching it. Warn before converting rich text to plain text. Prefer an explicit URL, then text, then a still image. Allow the user to change the selection at confirmation. Notify the host only after staging succeeds.
- If sync changes a record during editing, keep the draft and offer **View New Version**, **Save as New**, and **Discard**. After permanent deletion, allow only an explicit save under a new ID or discard. Check the revision before undoing a deletion.
- Update last-used time after copying succeeds. A timestamp failure must never trigger another clipboard write. Restore trashed records before copying. For oversized images, show original dimensions and offer resizing or cancellation. Never silently truncate.
- Provide menu equivalents for swipe actions. Label copy actions, sync status, and thumbnails for VoiceOver. Avoid reading full content by default. Target at least 44 × 44 pt per control. Support Dynamic Type and light and dark appearances. Combine text and icons for status.

## Reconcile with the documentation service

Search the current `source/uclip/` manifest by title and path for iOS, iPhone, mobile, and sync protocols, excluding `snapshots/`. Download originals read-only from their listed URLs into a separate temporary location. Record each full ETag and SHA-256 digest. Compare scope first, then screens, data models, and acceptance criteria. Keep both versions when no common baseline exists. For differences between documentation and implementation, record the exact section, affected interfaces, and open decisions. Keep documentation credentials separate from UClip sync credentials.
