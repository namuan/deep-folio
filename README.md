<p align="center">
  <img src="DeepFolio/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="80" alt="">
</p>
<h1 align="center">Deep Folio</h1>
<p align="center"><strong>Read PDFs one paragraph at a time.</strong><br>
A native iPhone reader that fits the text to your screen and keeps the original page a tap away.</p>
<p align="center">iOS 18+ &nbsp; · &nbsp; Works offline &nbsp; · &nbsp; No account required</p>

<p align="center">
  <img src="Artwork/Screenshots/cinematic.png" width="30%" alt="Cinematic reading on Sepia, with one paragraph highlighted and the surrounding text dimmed"> &nbsp;
  <img src="Artwork/Screenshots/midnight.png" width="30%" alt="Midnight reading settings with a live preview and nine paper colors"> &nbsp;
  <img src="Artwork/Screenshots/sage.png" width="30%" alt="The same passage in Palatino on textured Sage paper with neighboring paragraphs emphasized">
</p>
<p align="center"><em>The quiet hour</em>, the built-in sample book, in Sepia, Midnight and Sage.</p>

## Find your reading rhythm

**Follow one paragraph.** Cinematic reading starts on by default. As you scroll, the surrounding text dims and a wash of color fills the next paragraph. Move the focus higher or lower, adjust its size and weight, or turn Cinematic reading off to keep neighboring paragraphs in focus too.

**Make the page yours.** Open **Aa** to try six typefaces and nine paper colors on the passage you’re reading. Fine-tune contrast, margins and spacing, add a little paper grain, then save the combination as a preset for other books.

**Keep a passage.** Press and hold a paragraph in Reflow, adjust the selection, then copy or highlight it. Open the highlighter menu to revisit saved passages or [export them as Markdown](docs/Guide.md#copy-and-highlight-passages) with chapter and page references.

**Inspect a figure.** Tap an inline illustration, table or equation to open it full screen. Pinch or double-tap to zoom, drag to pan, then close it or swipe down when zoomed out.

**Check the original.** Tap **Source page** to see the full layout. Close it to return to the same passage. Switch between **Reflow**, **PDF** and **Text** whenever you need to compare the layout or extraction.

**Pick up where you stopped.** Leave a book open to resume at your passage. A temporary tint marks your place. The chapter progress line stays visible when the controls fade, and a reading-time estimate appears once you’ve built up enough history.

## Try it in Simulator

On a Mac with Xcode and an iPhone simulator installed, run from the repository root:

```sh
./run-simulator.sh
```

The script defaults to iPhone 18 Pro Max. To use another installed simulator, pass its name, for example `./run-simulator.sh "iPhone 17"`. The first build may need internet access to fetch GRDB.

1. Tap **Add a sample book**. No PDF download needed.
2. Open **Aa → Scroll**, tap **Done**, then scroll slowly to see the focus move. With iOS **Reduce Motion** on, the highlight changes instantly.
3. Double-tap a word for a dictionary lookup, or tap the middle of the page to hide the controls.

**Prefer a real iPhone?** [Install with Xcode or `make deploy-device`](docs/Guide.md#install-on-your-iphone-from-this-mac).

## Your library stays on your iPhone

Deep Folio processes PDFs locally. Books, tags, presets, reading positions and reading history stay on the device. Keep your original PDFs: deleting the app removes its local library.

Reflow works best with selectable prose. Scans, protected pages and some complex layouts open in the original PDF view. There’s no OCR, and multi-column reading order can be imperfect.

[Reader guide](docs/Guide.md) · [Testing and development](docs/Guide.md#development) · [Project plan](PLAN.md)
