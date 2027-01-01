# Reflow performance and recovery

Run this from the repository root with Xcode and an installed simulator. Replace the destination with an available device if necessary.

```sh
xcodebuild test -project DeepFolio.xcodeproj -scheme DeepFolio \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro Max,OS=27.3' \
  -only-testing:DeepFolioTests/ReflowTests/testReflowPerformanceCorpus \
  -parallel-testing-enabled NO
```

Look for `ReflowBenchmark` in the test output or open the text attachment in Xcode. The benchmark creates a temporary library and never opens the user's library. Only aggregate metrics are reported.

## Simulator baseline

Debug build, iPhone 18 Pro Max simulator, iOS 27.3. One run of the figure budget test followed by the corpus test. The corpus contains the four-page specification and 30 generated PDFs: six sizes each of prose, inline images, equations, unruled tables and scans. Generated documents contain 2–7 pages. All 27 scan pages used original PDF fallback; the other 112 pages reflowed. The fixtures check text markers, expected figure counts, and equality of the first reading page and pagination after reopening the engine.

| Metric | Result | Scope |
|---|---:|---|
| Cold first layout, p95 | 158.62 ms | First reading page including neighbor extraction, SQLite writes and typesetting |
| Cached first layout, p95 | 0.84 ms | Fresh engine, existing database, first reading page and typesetting |
| Preparation, p95 | 209.92 ms | From cold start above through completion of all page checkpoints per document |
| Cache payload | 124,706 bytes | Sum of encoded page data, not the entire SQLite database |
| Peak resident memory | 271.5 MiB | Test process lifetime high-water mark, not the preview cache or isolated reader heap |

The final full unit-suite run reported 206.78 ms cold, 0.75 ms cached and 225.54 ms preparation p95, with the same cache payload and 316.4 MiB process peak. The broader suite runs other tests before the benchmark, so its RSS is not directly comparable with the focused run.

Percentiles use nearest rank across 31 documents, not repeated measurements of the same document. Cold means an empty Reflow cache, not a cleared OS filesystem cache. Import, library opening, drawing, animations and full-screen rasterization are excluded from layout timing. Use comparable test order and hardware when comparing results.

## Memory and recovery

- Previews are generated when drawn. Each layout retains at most four previews and 8 MiB of bitmap data, evicting the least recently used first. The reader normally holds three layouts. This is not a process memory limit.
- The full-screen viewer shows the preview while the Reflow actor opens an independent PDF handle and renders up to 300 DPI with a 3,000-pixel longest edge. Detail is not cached. A memory warning drops previews, stops speculative preparation at a page boundary, releases extraction resources and returns the viewer to preview resolution without resetting zoom. A cancelled render is discarded; Core Graphics cannot interrupt an in-progress draw.
- Run `DeepFolioTests/ReflowTests` for memory-warning simulation, cache corruption and parser upgrade checks. Invalid entries are rebuilt when read, not by scanning every cached page at launch. User records are stored separately.

## Independent Reflow corpus

The [manifest](../tools/reflow-corpus/deep-folio-corpus.json) covers 30 public works and 75 labeled PDF pages for [PLAN.md](../PLAN.md) steps 0.2 and 0.3. Its labels describe expected behavior. The simulator benchmark above still uses generated fixtures. Device measurements remain open.

From the repository root, use Python 3.9+ and curl. The first command checks the manifest and downloader offline. The next two prepare and verify only the 20 development documents.

```sh
python3 -B -m unittest discover -s tools/reflow-corpus
python3 tools/reflow-corpus/fetch_corpus.py
python3 tools/reflow-corpus/fetch_corpus.py --verify-only
```

The downloader writes PDFs and a blank `review.csv` under `~/DeepFolioCorpus/development/`. It preserves existing notes and rejects changed bytes. Use `--out` with a fresh directory outside the checkout for a new run. Inspect any mismatch before updating the pinned hash, license evidence or page labels. Eleven works have noncommercial restrictions. Keep source notices and check each record’s rights before reuse. Keep PDFs, completed sheets and device traces out of Git.

Use a temporary library. Compare the labeled pages with their originals. Page numbers include front matter and start at 1. The worksheet supplies the zero-based PDFKit index. Check the ordered landmarks, joins, furniture and named regions. For example, D09 pages 2–3 test a diagram followed by a sentence that continues across the page boundary.

- `reflow` requires readable text in order.
- `inline` requires intact source regions with their captions and surrounding text.
- `conditional` allows a recorded page-local fallback when order or grouping is unsafe.
- `original` requires the entire source page. Check the next page independently.

Reserve H01–H10 for evaluation. The manifest includes their labels, so use only the development worksheet during tuning. Freeze the build, thresholds and scoring rules before running the following commands. Review the separate `holdout/` worksheet and report its results separately.

```sh
python3 tools/reflow-corpus/fetch_corpus.py --holdout
python3 tools/reflow-corpus/fetch_corpus.py --holdout --verify-only
```

## Remaining validation

Run on an older supported phone and a current phone with long and image-heavy books. Measure visible first page, cached opening, page turns, font changes and peak physical memory in Instruments. Test actual memory pressure while zoomed, resume after interruption, and verify reading positions and highlights against the originals. Do not commit private documents or device traces.
