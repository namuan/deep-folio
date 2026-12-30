# Deep Folio · Reader and developer guide

[Overview](../README.md) · [Run in Simulator](#run-in-simulator) · [Install on iPhone](#install-on-your-iphone-from-this-mac) · [Smoke test](#five-minute-smoke-test) · [Development](#development)

## Reading a book

New books open in **Reflow** with paged text on warm sepia. **PDF** shows the original and **Text** shows PDFKit’s raw extraction.

- Swipe horizontally, tap the outer thirds of a reflow screen, or use the arrows to turn. One PDF page can span several screens. Tap the page number to jump by PDF page.
- Reflow starts each reading session with **Cinematic reading** on. It highlights the paragraph nearest your chosen position (40% from the top by default) and dims the rest. Turn it off under **Aa** to emphasize adjacent paragraphs too. In **Scroll**, Ink Spread fills each newly focused paragraph in the direction of reading. With iOS **Reduce Motion** enabled, the highlight switches instantly. Set **Paragraph focus → Background** above zero to see the fill.
- Reading controls hide automatically. Tap the middle of the page to show or hide them. The thin line at the top always shows progress through the current chapter. The footer shows the chapter name, progress percentage and an estimated time left once enough local reading history exists.
- Tap **Aa** to preview Reflow changes on a passage from the current page, or sample text when no passage is available. Choose Georgia, Palatino, New York, Charter, Avenir or Baskerville. Adjust size, margins, contrast and letter, word, line and paragraph spacing. Pick one of nine paper colors and optionally add paper grain.
- In **Aa → Presets**, save typography, paper and paragraph focus settings together. Select a name to apply it across books, save under the same name to replace it, or use **Delete preset**. Presets do not include book text or reading position.
- **Aa** also lets you follow system appearance, switch between **Paged** and **Scroll**, or turn on the resume context tint and left-edge brightness control. Dragging along the left edge when enabled adjusts brightness within safe limits and restores it when you leave the reader or background the app, unless brightness was changed separately.
- Double-tap a word in Reflow to look it up. The system dictionary is used when an offline definition is available; otherwise the lookup card explains that no dictionary is installed. The lookup card can be dismissed with **Close**, a swipe down or outside tap.
- Tap the list button for Contents. With a PDF outline it lists chapters; otherwise it lists PDF pages. If the current page contains bracketed, superscript or symbolic footnote markers, a Footnotes button appears in the footer and opens a card with the detected notes.
- From **Reflow** or **Text**, tap **Source page** below the page count to inspect the corresponding original PDF page. Pinch to zoom and drag to inspect details; closing returns to the same reading position.
- Leave a book open to resume on launch. On session restoration, the anchored passage is tinted for 30 seconds (tap to dismiss). **Library** returns to the bookshelf without forgetting the passage. Locked books always require reopening from the library. Settings apply across books; the view and position belong to each book.
- Add comma-separated tags from a book’s shelf row and tap a tag to filter the shelf. Tags are case-insensitively deduplicated and stay on this iPhone.
- Reading time, reading-rate estimates and session duration stay on this iPhone. No reading analytics leave the device.

Processing starts when a book opens, including after import. It uses a separate PDFKit document, saves each completed page locally and resumes missing pages on the next open. The first open after an upgrade may take longer to prepare. To keep your existing books, install over the previous version with the same bundle ID and team; do not uninstall first.

## Copy and highlight passages

In **Reflow**, press and hold a paragraph, or tap the highlighter in the top bar and choose **Select text**. The paragraph starts selected. Drag the handles to adjust the range, then choose **Copy** or **Highlight**. You can extend a selection into adjacent loaded text pages, but not across an original-PDF fallback. Selection is unavailable for encrypted or copy-restricted PDFs.

Open **Highlighter → Highlights** to see the current book’s passages in reading order. Tap a passage to jump back to it, or swipe left to delete it. **Export Markdown** opens the iOS share sheet for `Highlights.md`, including the book title, chapter and original PDF page references. Highlights stay in the local library, not in the original PDF. Deleting a book deletes its highlights.

## Run in Simulator

From the project directory on a Mac with Xcode installed:

```sh
./run-simulator.sh
```

This boots the iPhone 18 Pro Max, opens DeviceHub (or Simulator on older Xcode versions), builds the current Debug app, installs it and launches it. If DeviceHub shows its device list, select the booted iPhone to view the screen. Rerun after code changes. It keeps your simulator library. The first build may need internet access to download GRDB.

To choose a different iPhone, run `xcrun simctl list devices available` and pass its name or UDID, for example `./run-simulator.sh "iPhone 17"`. Use a UDID to select a specific iOS version.

## Install on your iPhone from this Mac

1. Open `DeepFolio.xcodeproj` in Xcode. The generated project is included. Allow Xcode to resolve the pinned GRDB.swift 7.12.1 package on the first build. No project generator is needed to run it.
2. Connect and unlock your iPhone. Trust the Mac if prompted. Select the phone as the run destination for the **DeepFolio** scheme. Xcode must support the iOS version installed on the phone.
3. If requested, enable **Settings → Privacy & Security → Developer Mode** on the phone, restart and confirm. The option may appear only after pairing with Xcode.
4. In Xcode **Settings → Accounts** add your Apple Account if needed. Select the blue project → **Targets → DeepFolio → Signing & Capabilities**. Leave automatic signing on and select your development team or Personal Team. If the bundle ID is unavailable, change `app.deepfolio.reader` to a unique reverse-domain ID you control. Keep that ID for later updates.
5. Press **⌘R**. Xcode signs, installs and launches the app. If iOS requests developer trust, follow its instructions under **Settings → General → VPN & Device Management**. Once launched, stop debugging and reopen Deep Folio from the Home Screen.

From Terminal, you can build, install and launch with `make deploy-device DEVICE_ID=YOUR_DEVICE_UDID`. Add `DEVELOPMENT_TEAM=YOUR_TEAM_ID` if Xcode needs an explicit signing team. Find the current device ID with `xcrun devicectl list devices`; both values are runtime inputs and are not stored in the repository. The phone must be paired, trusted and unlocked.

A free Personal Team normally requires reinstalling from Xcode every seven days. A simulator app or unsigned device build cannot be installed directly. Apple may require internet access for provisioning; the reader itself needs no account or network.

## Five-minute smoke test

- From an empty shelf tap **Add a sample book**. Choose **PDF** and pinch to zoom. Toggle the viewfinder at top right to inspect detected lines. Compare **PDF** with **Text**. Check the title, both paragraphs and their order.
- Select **Reflow**. Check that “At six” and “She opened” are separate paragraphs. Advance to page 2. The left column should finish with “turns east.” before “Next, read down this column.” Tap **PDF** to compare, then return to **Reflow**.
- Page 3 is an image. Confirm **Reflow** shows the original automatically, then go back to page 2 and check reflow resumes. In **Text** on page 3, tap **Show original**. Tap the page count to jump to page 1. Rotate and try again.
- Return to **Library**. Choose **Import PDF** and select an unlocked prose PDF in Files. In Reflow increase the text size until a page fills several screens. Turn to the second screen. Note the opening words, rotate, change theme and margins, switch to PDF and back. Check the passage is still visible.
- Force-quit with the reader open. Relaunch in airplane mode. Check the book, reading settings and passage restore automatically, with the context tint around the passage for up to 30 seconds. Tap the tint banner to dismiss it. The thin chapter progress line should remain visible when controls are hidden. Tap the center of the page to show controls again. Open Contents and jump to another page. Close with **Library**, relaunch and verify the bookshelf appears. Tap the cover to resume.
- Open reading settings and try **Match system appearance**, **Resume context tint** and **Left-edge brightness**. Drag near the left edge to change brightness, then background the app and verify brightness is restored unless you changed it separately. Double-tap a word in Reflow; dismiss the dictionary card with **Close**, swipe down or outside tap. Read the **Reading Focus** guidance.
- Import an identical copy with another name. Confirm only one row exists and progress is unchanged. From another app that offers **Open in** or **Share**, choose Deep Folio for a PDF and check the same behavior.
- Try a password-protected PDF. Cancel the prompt, reopen the locked row, enter a wrong password, then the correct one. Closing and reopening should ask again. No preview image should appear for encrypted books.
- Cancel a large import, then retry. A cancellation before the validated checkpoint should not add a book. A committed copy should be available after relaunch. Tap trash, cancel, then confirm removal. Verify the source in Files survives and the row stays gone after relaunch.
- Record the device, iOS version, build, page number, expected result and what happened. Share only non-sensitive examples.

**Limits:** Pagination starts a fresh screen at each PDF boundary except where reflow has joined a paragraph. The continuation is displayed once, on the earlier page. Reflow tracks a line of text, not gaze or an exact pixel; PDF and Text navigation save whole pages, not zoom. PDF pages keep their original colors. Headings, line breaks, hyphens, repeated margins and columns are heuristic. Check the original if the order looks wrong. Reflow can display standalone images, some framed diagrams and tables, and isolated equations between paragraphs as inline PDF crops. Tap a crop to open it full screen. Pinch or double-tap to zoom, then drag to pan. Swipe down at the original scale or use Close to return. Text inside these crops is not selectable in Reflow. Scans, encrypted or copy-restricted documents, rotated pages and unsupported layouts stay in original view. Dictionary definitions depend on dictionaries downloaded to iOS; no definition service is contacted. Chapter progress and time estimates need enough local reading history and are approximate. No OCR, linked footnote cards, ebook pagination or separate Share extension yet. Files in a cloud provider may need downloading before import. Deleting the app removes its local library; keep your originals.

## Development

Use **⌘U** with an iPhone simulator for the document and UI tests. The specification PDF belongs to the test bundle only. To build for a device without installing or signing:

```sh
xcodebuild build -project DeepFolio.xcodeproj -scheme DeepFolio -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/device CODE_SIGNING_ALLOWED=NO
```

Project structure is defined in `project.yml` (XcodeGen 2.44.1). After changing targets or adding source files run `xcodegen generate`. Regeneration replaces manual project settings; reselect the local signing team and bundle ID afterward. Keep personal signing settings and private PDFs out of source control.
