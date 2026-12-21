# AmanMacApp

A native macOS SwiftUI starter for building apps with familiar macOS navigation, system controls, and a reusable design foundation.

## Run

Requires Xcode or the Swift toolchain on macOS 26 or later. Apple Intelligence summarisation requires a supported Apple silicon Mac (M1 or later) with Apple Intelligence available.

```sh
./scripts/run-macos-app.sh
```

The script builds and launches `.build/AmanMacApp.app` as a native macOS app bundle. `swift run AmanMacApp` compiles and runs the SwiftPM executable directly; it does not package or launch it through macOS Launch Services.

The app script uses a temporary clean Release build and removes its scratch directory when it exits. To remove duplicate numbered Debug/Release symlinks created by Xcode's SwiftPM integration, run `./scripts/clean-build-links.sh`; canonical build links and cached products are preserved.

You can also open `Package.swift` in Xcode to build and run the app from the IDE.

## Structure

- `AppShellView` owns the adjustable split layout and top-level section routing.
- `Features` contains focused screens; `Components` contains reusable interface elements.
- `DesignSystem/DesignTokens.swift` is the home for shared layout and visual tokens.

Add a feature by defining its destination in `AppSection`, then implement its view under `Features` and connect it in `AppShellView`.

The main window uses a native, draggable split view. Its navigation sidebar opens at its minimum width; the content area has its own header and toolbar alongside the unified window title bar and toolbar. Overview reports indexed Photos folder, archive folder, and image counts, the number of items and folders with current summaries, and the number of knowledge-base entries. Browse shows the album list, items in the selected album, and a preview with the album summary. Select an album to see its items in order, then select an item to inspect it. The image preview supports pinch-to-zoom, dragging while zoomed, and overlay zoom-in, zoom-out, and fit controls. Filter the album list by prefix or submit a query from the Browse toolbar with Return or the Search button to search the full-text index.

Each application window is a saved research window with an editable name and its own selected view and search context. Use **File > New Research Window** or **File > Open Research Window** to start or reopen one; **Save a Copy…** creates a separate copy. Closing a window preserves it. To permanently remove a saved research window, use **File > Delete Research Window…** and confirm the deletion; archive material is unaffected.

Choose **File > Import Photos…** to request read access to Photos and list top-level folders with recursive image counts. Select a folder and choose **Import** to download cloud-only images as needed, recognize text on-device with Vision at full resolution, and store searchable text and OCR bounds in a local SQLite FTS5 index at `~/Library/Application Support/Aman/photos.sqlite`. The index retains Photos asset references, folder and album hierarchy, parsed archive fields, and each image's position in its album. Repeated imports skip already indexed images while refreshing their location and order. Image data is processed in memory and is not copied into the index; Photos items are not modified. Cancelling stops the current PhotoKit request and preserves completed work. Unreadable images are reported with their hierarchy and skipped while the rest of the folder is processed. Existing `ocr-index.json` data is migrated to SQLite on first access. Use **Settings > Storage** to delete all locally imported photo text and index data without changing Photos originals.

Use **Browse** to navigate the imported folder hierarchy in item order, or **Search** to find recognized text and inspect matching items with OCR highlights and their full archive location. Search can also answer questions about matching items, cite item and folder titles, and list the unique cited items below the answer. **Semantic Search** retrieves OCR chunks with on-device English sentence embeddings combined with full-text keyword search, then asks the configured reasoning model to answer from the best-ranked items and display citations. Its recent-questions menu keeps the ten most recent questions on this device for quick reuse. **Knowledge Base** groups detected people, places, things, events, concepts, and organizations. Its **Citations & Image** tab lists source items and opens their scanned images; **Facts** lazily generates and caches a sourced narrative for the selected topic, with citations at the end. Filter entries by detected type using the picker above the list, or choose **Any** to disable filtering; entries with multiple detected types match each applicable type. Names are matched without punctuation or regard to type, and digit sequences separated only by whitespace or punctuation are excluded. Distinct original type labels are retained in a separate catalog. Use **Rebuild** on the Overview knowledge card to clear and re-extract the knowledge base.

**Settings > Language models** reports Apple Foundation Models availability. Page and album summaries, question answering, knowledge extraction, sourced facts, and suggested document abstracts all use Apple's on-device model; OCR and prompts are not sent to a remote language-model service. A supported Apple silicon Mac (M1 or later) with Apple Intelligence available is required. To fit the system model's smaller context window, Aman bounds long inputs; question answering uses up to six matching items with short OCR excerpts.

**Settings > Drafting styles** stores named drafting instructions locally, with sample styles available on first launch. Add, edit, or delete styles; changes are saved automatically.

Items with OCR text and no current summary are processed sequentially by a background worker. Apple Foundation Models generates a title and summary targeting about 50 words without enforcing a word count; page numbers are not inferred. The same on-device model extracts supported knowledge entities from each item's OCR text and stores entity-to-item citations locally. Pending summaries and extractions are derived from missing or stale records rather than a separate job table, so incomplete work is discovered again at launch. A malformed response for one item or folder is isolated: the worker shows the first failure in the Overview, continues with other work, and leaves failed work pending for a later retry. Model unavailability and storage errors still pause processing. After all items in a folder have current summaries, the worker creates a meta-summary answering “What’s in this album?” Its length adapts to whether the folder has a specific subject or diverse contents. Overview reports items and folders summarised and can start or retry the remaining work. The Items list displays item titles and summaries, falling back to OCR text until a current summary is available; the window footer shows remaining work.

Language-model requests and responses are not logged. Generated text and source content remain in the local Aman index or the research product where they are used.

## UI conventions

Use semantic system colors, SF Symbols, platform-native controls, and standard SwiftUI typography so the interface follows system appearance and accessibility settings. Prefer clear hierarchy, comfortable spacing, concise labels, and resizable layouts over fixed-position designs. Keep shared styling in the design system and build new screens from small, reusable components.
