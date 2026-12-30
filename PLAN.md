# Deep Folio — iPhone delivery plan

**Status:** [v0.5.0](README.md) implements Phase 4 reading-flow features and preserves v0.4.0 reading behavior. Phase 5.1a is installed on a physical test device. Phase 4 includes a source-page peek, safer brightness restoration, an original-PDF fallback for empty Reflow layouts, explicit canvas redraw after layout, and a Reflow focus group spanning the center paragraph and its immediate neighbors; the center is strongest, line scaling is fitted to the canvas width, and focus transitions are eased to reduce rapid switching. The full simulator suite previously passed 43/43; the latest focused Reader tests passed 12/12, focused Reflow UI tests passed 3/3, and a generic iOS device build succeeded. The canvas-redraw build was installed and launched on a physical test device. The smoothly transitioning focus still needs manual verification on a physical test device. **Next:** Verify the Phase 4 interactions on-device, then finish the Phase 5.1 shelf organization slice.

**Source:** [Private Long-Form PDF Reader, spec v2.0](Evidence-Based-Mobile-PDF-Reader-Spec.pdf), plus the implementation review. The adjustments below are proposed engineering decisions, not measured results.

**Release outcome:** Import a book, read it comfortably without a connection, inspect difficult content without losing your place, and resume at the same passage after changing the text size, rotating the phone or quitting the app. Find, annotate and export passages without sending the library to a service.

## How to use this plan

Work through the milestones in order. Start each task with a failing test or a reproducible manual check. Mark it complete only after verifying the result. At each exit gate, record the build, device, OS, fixtures, results and outstanding issues in the evidence log. If a gate fails, fix it or document an explicit scope decision before advancing.

| Milestone | What the reader can do | Depends on |
| --- | --- | --- |
| 0. Feasibility | Compare extracted text against real pages on an iPhone | Test books and device |
| 1. Local library | Import, reopen and remove PDFs safely | Engine choice |
| 2. Reflow | Read a faithful text stream with source fallback | Durable original and import jobs |
| 3. Reader MVP | Finish a book offline and resume at the same passage | Source-mapped document |
| 4. Reading flow | Navigate and inspect content without losing context | Stable pagination and anchors |
| 5. Personal library | Search, organize, annotate, export and transfer books | Persisted anchors and library |
| 6. Release | Use the full app privately and reliably every day | All preceding gates |

## Decisions and boundaries

- **Target:** Native iPhone, proposed iOS 18 minimum. Confirm the oldest supported phone and a current phone before benchmarking. Private, single-user installation first. No account, sync, backend, ads or remote analytics.
- **Stack:** Swift, SwiftUI for the library and controls, UIKit + Core Text for reading, Swift Concurrency for cancellable work, SQLite via GRDB for local records. Use PDFKit for original view if it renders the test corpus faithfully; otherwise reuse the selected engine.
- **Engine:** Evaluate MuPDF first. Resolve AGPL/commercial obligations for the intended distribution before committing. Evaluate PDFium if licensing, build integration or extraction quality blocks MuPDF. Record the choice, pinned version and required notices. Revisit before any wider distribution.
- **Fidelity:** Prefer original content over confident-looking errors. Never require successful reflow to read a valid PDF. Keep the unmodified original, including for scanned books. Offline Vision OCR is a separate optional follow-up, not a condition for v1.
- **Reading defaults:** Treat the spec's typography, context tint and gradient as comfort hypotheses. Make them adjustable; do not claim measured comprehension benefits. No RSVP or forced word bolding.
- **iOS limits:** Use system appearance or manual dark mode, not raw ambient-light readings. Offer instructions for a user-configured Reading Focus automation, not automatic Focus activation. Verify dictionary availability and offline behavior before choosing the lookup implementation.

## Architecture to preserve

`Original PDF → extraction → semantic document → layout → reading surface`

| Proposed area | Responsibility and invariant |
| --- | --- |
| `Documents/` | One PDF engine adapter for glyphs, geometry, page rendering and crops. Normalize rotation and crop boxes once. |
| `Reflow/` | Versioned intermediate representation (IR): ordered blocks, roles, text, confidence and mappings back to PDF pages and rectangles. No screen geometry. |
| `Layout/` | Derive page breaks from IR, viewport, type and spacing. Cache by all layout inputs. Never re-extract a PDF for a presentation change. |
| `Persistence/` | Store originals and durable user records in Application Support. Keep rebuildable IR, thumbnails, layouts and renders separate from user data. |
| `Reader/` | Share one position model between paged, scrolling and original views, lookups, search, bookmarks and highlights. |
| `Library/`, `App/` | Own imports, job recovery, bookshelf, settings, lifecycle, last-open document and temporary Wi-Fi service. |

**Position contract:** Save document ID, block ID, text offset, source page/rect and nearby text. Save layout settings separately. Restore the same geometry when possible; after repagination, show the anchored passage. After a parser upgrade, rematch with source coordinates and text. If ambiguous, open the original page and retain unresolved annotations rather than silently moving or deleting them.

## 0. Prove extraction before investing in the interface

- [x] **0.1a** Initialize source control and an iOS 18+ Xcode app with unit and UI test targets. Build and launch on the simulator.
- [x] **0.1b** Sign, install and launch on the physical iPhone 18 Pro Max. Verify saved page progress.
- [ ] **0.1c** Complete the remaining [smoke test](README.md#five-minute-smoke-test) and confirm the oldest supported test phone.
- [ ] **0.2** Assemble 30 legally usable books/articles covering clean prose, running headers, title pages, columns, footnotes, tables, equations, scans and broken character maps. Keep private PDFs out of source control. Add separate small fixtures for locked, corrupt, rotated and unusually large files.
- [ ] **0.3** Label representative pages with expected body text, order, joins, furniture, figures and appropriate fallback. Reserve 10 documents for validation, not tuning. Record fixture IDs and hashes so comparisons are repeatable.
- [x] **0.4a** Build a diagnostic view showing source pages, extracted text and detected line bounds using PDFKit as a baseline.
- [ ] **0.4b** Measure time to first usable page, full extraction time, peak memory and cache size. Compare MuPDF with the baseline on the same fixtures after resolving integration and licensing.
- [ ] **0.5** Select the engine and record licensing, build steps, known failures, baseline results and which documents must fall back. Confirm source rectangles map correctly on rotated pages.

**Exit:** A physical phone shows correctly ordered prose and accurate source locations on representative clean pages, opens a scan in original mode and reports extraction failures without crashing. The engine decision is recorded before library integration.

## 1. Make local import reliable

**Scope decision:** Proceed with library work while the remaining device checks and engine comparison are open. Use PDFKit provisionally; keep originals independent of the parser. The signed build uses iOS document handling for Open In, not a Share extension. Reflow processing jobs, indexes and annotations do not exist yet.

- [x] **1.1a** Add GRDB migrations, staged streaming copy, PDF validation and SHA-256 duplicate detection. Reimport the same bytes under a different name without resetting progress.
- [ ] **1.1b** Verify Files and system Open In on device. Decide whether a separate Share extension and App Group are still needed for apps that cannot hand off via Open In.
- [x] **1.2a** Test cancellation, invalid files, missing originals, locked PDFs and incorrect passwords. Retain only the encrypted source for locked content, without passwords, plaintext caches or cover previews.
- [ ] **1.2b** Exercise low storage, file-provider access and interruption on the physical phone. Add processing states with the Phase 2 pipeline.
- [x] **1.3** Show cover, title and progress. Reopen at the last PDF page, retry by reimporting a missing file, and confirm deletion without touching the external source.
- [x] **1.4a** Persist validated import checkpoints, publish them on restart, clean abandoned partial copies, and remove covers and progress with their book. Verify no resurrection on restart.
- [ ] **1.4b** Extend cancellation and cleanup to reflow caches, indexes and annotations when those are added.

**Exit:** Import from both entry points, disconnect, quit mid-import, reopen, retry and import a duplicate. Verify one intact book. Delete during processing and relaunch: no resurrected record, orphan file or last-book crash.

## 2. Build the five-stage reflow pipeline

The preview uses PDFKit and Core Graphics. It keeps the existing original and raw text controls, adding a Reflow tab with scrolling inside each PDF page. Complete per-page cache entries, not full-book layouts, are the unit of recovery. These fixtures are not a substitute for the 30-document validation gate.

- [x] **2.1a Extract:** Capture line text, font, geometry and source ranges. Check represented text for loss, flag missing text and suspect encodings, and detect graphics operators.
- [ ] **2.1b** Add fine-grained span and glyph mapping and recover individual image/vector regions; compare engine fidelity.
- [x] **2.2a Group:** Use midpoint, type size, indentation and spacing to group paragraphs, headings and list items.
- [ ] **2.2b** Check quotations, unusual typography, multilingual line breaks and intentional spacing against labeled material.
- [x] **2.3 Strip furniture:** Vote on repeated outer-band lines with matching font profiles, protect first pages and large headings, retain source lines for excluded material. Corpus accuracy not measured yet.
- [x] **2.4a Order and join:** Order clear paired columns below spanning headings, join likely split paragraphs across adjacent pages and distinguish selected hyphen cases.
- [ ] **2.4b** Handle nested and irregular columns, spanning regions, additional languages and ambiguous compound words. Measure joins against labeled pages.
- [x] **2.5a Cache:** Store versioned blocks and fallback reasons in SQLite per page. Resume after interruption, rebuild incompatible entries and cascade deletion without updating reading progress.
- [x] **2A** Preserve standalone images, framed diagrams, aligned tables and isolated equations as inline source regions. Open a higher-resolution crop with pinch, double-tap, pan and dismissal in paged and continuous reading. Keep ambiguous layouts in PDF view.
- [ ] **2.5b** Add block-level confidence, footnote links and outline anchors.
- [x] **2.6a** Keep the source page visible in Reflow when text is unavailable, protected, or recognized as unsafe to reorder. Allow direct PDF comparison at the same page.
- [ ] **2.6b** Add column-snap crops. Verify source continuity at mixed-mode boundaries across the validation corpus.
- [x] **2.7a** Generate previews lazily with byte and count limits, render source crops up to 300 DPI off the main thread, and evict rendered assets on a memory warning. Test cache rebuild and parser upgrades without changing reading progress or highlights.
- [x] **2.7b** Record a repeatable [simulator baseline](docs/Performance.md) for extraction, cached layouts, preparation, process peak memory and cache payload.
- [ ] **2.7c** Validate the memory budget under physical-device pressure and repeat measurements with the independent 30-document corpus.

**Exit:** Run the labeled corpus checks below. Compare mixed-layout books side by side with originals. A difficult page does not disable reflow for the rest of the book. No known silent loss of a chapter, paragraph or figure in the validation sample.

## 3. Deliver the end-to-end reader MVP

- [x] **3.1** Typeset deterministic pages with Core Text. Target 35–45 characters per line and 1.4–1.5× line spacing where comfortable. Respect Dynamic Type, adjustable size, margins and spacing, Unicode breaks, paragraph spacing and widow/orphan handling.
- [x] **3.2** Default to Warm Sepia and paged reading. Add True Light, Dim-Room Dark, optional continuous scroll, tap zones and swipe turns. Precompute nearby pages; invalidate only affected layouts.
- [x] **3.3** Implement the position contract. Write progress during reading and on backgrounding. Restore the last book directly on launch, with a clear path to Library. Handle first launch, deleted books and locked documents safely.
- [x] **3.4** Preserve the visible passage across rotation, text changes, layout modes and original/reflow switches. Test passages split across PDF and display pages. Ensure each source range appears exactly once when paging forward and back.

**Exit:** In airplane mode, finish a book, inspect an original page, change text size, rotate, force-quit and reopen. The same passage is visible, preferences persist and instrumentation shows no PDF re-extraction for layout changes.

## 4. Protect reading flow

- [x] **4.1** Hide reading chrome; retain the thin chapter progress line. Center tap reveals Library, table of contents, PDF toggle, theme, layout, typography, chapter progress and estimated time left when enough history exists. Provide accessible alternatives to every gesture.
- [x] **4.2** Add a dismissible 30-second context tint on session restoration and system-linked dark mode. Respect Reduce Motion in reader animations. Use the saved reading anchor rather than implying eye tracking.
- [x] **4.3** Resolve competing gestures for word taps, selection, page turns, footnotes and zoom. Show anchored footnote and dictionary cards with outside-tap, swipe and accessible dismissal. Use a licensed local dictionary for custom definitions if required; handle unavailable languages offline.
- [x] **4.4** Add a source-page peek from Reflow/Text. The original PDF view supports pinch zoom and panning for figures, equations and wide tables; closing preserves the reading position and returns accessibility focus.
- [x] **4.5** Add opt-in left-edge brightness adjustment with bounded changes and restoration on exit/background unless the user changed brightness separately. Include Reading Focus setup guidance.
- [x] **4.6a** Keep session duration and reading-rate estimates local; persist them per book without sending analytics.
- [ ] **4.6b** During voluntary validation only, compare page-back frequency, reread dwell and time to resume with tint/gradient on and off. Record comfort feedback, not inferred comprehension.
- [x] **4.7** Emphasize the whole Reflow paragraph nearest screen center and its immediate neighbors, strongest at center; fit text to line width and increase line height. Focus follows scroll and page turns.

**Exit:** Perform every interaction in the spec's three wireframes and session flows on device. Verify dismissal never turns a page, overlays never overwrite the reading anchor and no system setting is unexpectedly changed after leaving the reader.

## 5. Complete library and study tools

- [ ] **5.1** Finish the cover bookshelf, tags, progress, import status and document management. Link PDF outlines or detected headings to navigable chapters; provide page navigation when no outline exists.
- [x] **5.1a** Add normalized, persistent local tags, shelf filtering, edit UI and deletion cleanup. Full simulator coverage passed 42/42.
- [ ] **5.1b** Show meaningful import status and close remaining shelf-management gaps.
- [ ] **5.2** Add local full-text search with snippets, next/previous match and return to reading position. Support text selection and copying where permitted. Explain when no searchable text is available.
- [ ] **5.3** Persist bookmarks, highlights and notes using source-backed ranges. Support creation, editing, deletion and navigation across page boundaries. Export selected book highlights and notes as Markdown with title, chapter and source-page references via the system share sheet.
  - Reflow selection and highlights: [Reader guide](docs/Guide.md#copy-and-highlight-passages). Selection uses the current and adjacent loaded text pages. Highlights are separate from the rebuildable cache. Bookmarks, notes, editing saved ranges and choosing an export subset remain open.
- [ ] **5.4** Add an explicitly started local Wi-Fi upload page with short-lived pairing, size limits and the same validation as Files. Request local network access only here. Stop on demand, timeout or backgrounding. Do not expose library downloads or leave a listener running.

**Exit:** Import over Wi-Fi, stop the server, tag a book, search, annotate across a page break, change type size, rebuild IR and relaunch. Verify all anchors and exported Markdown against the original. Confirm expired pairing fails and deletion clears search results and annotations.

## 6. Validate and ship the private build

- [ ] **6.1** Run unit, corpus, integration and UI tests on a clean install and an upgrade with existing books. Test interruptions, low storage, memory pressure, cancellation, database migrations and restoration after cache eviction.
- [ ] **6.2** Run VoiceOver, large Dynamic Type, contrast, Reduce Motion and gesture-alternative checks across import, reading, lookup, annotations and export. Verify no clipped text or inaccessible controls on the smallest supported screen.
- [ ] **6.3** Profile release builds on the agreed phones. Check cold and warm opens, repeated page turns, long reading sessions and high-resolution figures. Investigate sustained memory growth, main-thread stalls and battery drain.
- [ ] **6.4** Audit network activity in connected and airplane modes, file protection, backup policy, logs, share-extension staging and Wi-Fi shutdown. Document what remains on device and what leaves only by explicit user action.
- [ ] **6.5** Complete a daily-use trial with a prose book, a complex article and a scan. Fix data loss, wrong-order text, crashes, privacy failures and inaccessible core paths before signing off.
- [ ] **6.6** Archive a signed build, dependency notices, reproducible setup/install steps, known limitations and upgrade/recovery instructions. Install the archive on the target phone and rerun the offline smoke test.

**Exit:** All required gates pass, measured results are recorded and the signed build survives a real reading session and upgrade without losing books, position or annotations.

## Acceptance scorecard

These are proposed targets, not promises. Measure release builds on physical devices. Report by device, document type and size. Use at least 20 samples per timed interaction per device for p95. Record cold and warm results separately. Do not count a placeholder as readable content.

| Check | Target or required evidence |
| --- | --- |
| First readable page | p95 < 2 s from selecting a locally available, unlocked standard prose PDF to legible original or reflow page. Report large/complex files separately. |
| Full cold parse | Record time, memory and storage across all 30 documents. Report fraction under the spec's 2 s goal separately; do not block reading on full parsing. |
| Cached open | p95 < 300 ms from selecting a cached book to its saved passage. |
| Page turn | p95 < 100 ms from accepted input to next page visible for cached prose. |
| Type-size change | p95 < 250 ms to visible repaginated content, anchored to the same passage. |
| Furniture removal | Fewer than 0.5% of labeled non-furniture lines incorrectly removed. Report counts, missed furniture and protected headings separately. |
| Reading fidelity | Report order, paragraph joins, missing/duplicate blocks and fallback rates by type on held-out books. Clean prose must reflow; fallback alone is not a pass. |
| Recovery | Same anchored passage after restart and layout changes; all user records survive cache rebuild and upgrade. No orphaned files after deletion. |
| Privacy | Zero app-initiated network traffic outside an explicitly active local Wi-Fi import session. Verify with network instrumentation, not just airplane mode. |

## Evidence log

Append one row per gate or retest. Link detailed results rather than storing private book text here.

| Gate | Build / device / OS | Fixtures and checks | Result / evidence | Next action |
| --- | --- | --- | --- | --- |
| Planning | No build | Spec v2.0 and review | Implementation not started | 0.1 — confirm target and create project |
| 0.1a / 0.4a | 0.1.0 (1), iPhone 17 simulator, iOS 26.5 | Spec, generated prose, columns and image-only pages; invalid and locked files | PDFKit baseline: extraction, navigation, original fallback and temporary copy tests passed. No production engine selected. | 0.1b — device signing and manual test; 0.2 — corpus |
| 1 — partial | 0.2.0 (2), iPhone 18 Pro Max simulator, iOS 27.3 | 10 unit/integration and 2 UI tests, including restart at page 2, deletion, recovery and encrypted imports | 12 passed, 0 skipped, no runtime warnings. Debug device build signed and provisioned for the physical iPhone 18 Pro Max, not deployed. | Manual device checks deferred; see [smoke test](README.md#five-minute-smoke-test). |
| 0.1b / 1.3 | 0.2.0 (2), physical iPhone 18 Pro Max, iOS 27.2.1 | USB deployment and manual reading | Installation and launch succeeded. User confirmed reading progress is remembered. | Verify remaining import, recovery and extraction cases on device. |
| 2 — preview | 0.3.0 (3), iPhone 18 Pro Max simulator, iOS 27.3 | Sample, generated margin/column/graphics/locked fixtures, spec diagrams, simulated library migration, cache invalidation and reader UI | 21/21 tests passed, no skips or runtime warnings. Verified device signature and provisioning, not installed on phone. | Compare real books with originals on device; test mixed pages and measure accuracy before adopting the engine. |
| 3 — reader MVP | 0.4.0 (4), iPhone 18 Pro Max simulator, iOS 27.3 | Paged Core Text layout, Unicode line breaks, widow/orphan checks, passage anchors across type/rotation/block changes, cross-page source mapping, locked-book privacy, reader persistence and cascade deletion, UI flows for settings, page turns, scroll and resume | 28/28 tests passed, 0 skipped, 0 runtime warnings. Device build signed, provisioned and installed on the physical iPhone 18 Pro Max. Launch was not verified because the phone was locked. | Unlock the phone, launch v0.4.0 and run the [smoke test](README.md#five-minute-smoke-test), including existing-library upgrade and offline resume.
| 4 — implementation | 0.5.0 (5), iPhone 18 Pro Max simulator, iOS 27.3; physical iPhone 18 Pro Max, iOS 27.2.1 | Immersive chrome, context tint, word lookup, offline dictionary fallback, footnote card, brightness adjustment, reduced motion and persisted reading-time estimates | 40/40 simulator tests passed, 0 skipped, no runtime warnings. v0.5.0 signed, installed over v0.4.0 and launched on-device; manual checks pending. | Complete the Phase 4 manual reading-flow checks. Figure/table zoom, accessibility audit and real-book testing remain open. |
| 5.1a — tags | 0.5.0 (5), iPhone 18 Pro Max simulator, iOS 27.3; physical iPhone 18 Pro Max, iOS 27.2.1 | Normalize, persist, edit and filter shelf tags; restart and deletion cleanup | 42/42 full simulator tests passed, 0 skipped; focused tag storage and UI tests passed 2/2. Debug update installed over the existing app with the same bundle ID and preserved app container; launch command succeeded after unlock. | Verify tag editing, filtering and persistence on-device; add import status and finish remaining Phase 5.1 shelf-management checks. |
