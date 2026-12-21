# AmanMacApp

A native macOS SwiftUI starter for building apps with familiar macOS navigation, system controls, and a reusable design foundation.

## Run

Requires Xcode 27 or the Swift 6.4 toolchain on macOS 27 or later.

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

**Settings > Language models** connects to Ollama, starts its local service if needed, and lists installed text-generation models for summarisation. `deepseek-v4.1-flash:cloud` is the preferred default when available; otherwise the app chooses an available local model. The endpoint and model selection are saved; if Ollama cannot be reached at launch, Settings opens to this section with the connection problem. Cloud models are marked with a privacy warning because OCR text is sent to their remote host. Context and output token limits are configurable from 4k to 256k in 4k (4,096-token) steps, and are sent to Ollama as `num_ctx` and `num_predict` respectively (defaults: 256k context and 4k output).

The **Use Apple Foundation Models** toggle selects Apple's on-device model instead. It requires macOS 26 or later, Apple Intelligence availability, and an M1-or-later Mac. When selected, item and folder summaries, knowledge extraction and facts, Seek and Ask / Semantic Search answers, and product abstracts use Foundation Models; prompts and archive text stay on this Mac and are not sent to Ollama. An unavailable Foundation Model produces an error rather than silently falling back to Ollama. Foundation Models use permissive content-transformation guardrails so source-supported historical material, including war and casualties, can be summarized and discussed plainly. Switching providers does not clear existing content or automatically start Foundation Model analysis. Existing summaries remain visible; use **Overview > Start analysis** to generate summaries with the selected provider. Running analysis with another provider may replace the single current summary for an item. Knowledge-facts caches are kept separately by provider/model.

The **Use Core AI with Qwen3 4B** toggle runs the same generation features with an exported, 4-bit Qwen3 4B model locally through Apple's Core AI framework. The provided export settings limit its context to 8K tokens for M1 memory use. It requires macOS 27 or later and an exported model bundle. To prepare one, install `uv`, clone [apple/coreai-models](https://github.com/apple/coreai-models), change into that repository, then run:

```sh
cd coreai-models
uv run coreai.llm.export Qwen/Qwen3-4B \
  --compression 4bit \
  --max-context-length 8192 \
  --stream-weights \
  --output-dir "$HOME/Library/Application Support/Aman/Models/Qwen3-4B"
```

Select the `qwen3_4b_4bit_dynamic` folder created inside the export directory in **Settings > Language models**, then use **Run Local Model Test** to verify inference. The model is not bundled with the app; its initial export downloads model files, while archive prompts and responses remain on this Mac. Core AI uses its own provider-specific summary and knowledge caches.

**Settings > Drafting styles** stores named drafting instructions locally, with sample styles available on first launch. Add, edit, or delete styles; changes are saved automatically.

Items with OCR text and no current summary for the selected model are processed sequentially by a background worker. It requests a title and summary targeting about 50 words without enforcing a word count; page numbers are not inferred. It also extracts supported knowledge entities from each item's OCR text and stores entity-to-item citations locally. Responses may vary in format, so JSON, labeled fields, and plain prose are normalized where possible. An unusable item response is reported and left pending while the worker continues with other items. Pending summaries and extractions are derived from missing or stale records rather than a separate job table. After all items in a folder have current summaries, the worker creates a meta-summary answering “What’s in this album?” Its length adapts to whether the folder has a specific subject or diverse contents. Overview reports items and folders summarised and can start or retry the remaining work. The Items list displays saved item titles and summaries, falling back to OCR text when no summary exists; the window footer shows remaining work.

When Ollama is selected, model discovery and generated requests are logged locally to `~/Library/Application Support/Aman/ollama-response.log`, including request bodies, successful and failed responses, HTTP status, transport errors, and decode errors. Summary and entity outputs request schema-constrained JSON; labeled `Title:` and `Summary:` text is also accepted when a model ignores the summary schema, and album summaries accept an `answer` JSON field when a model returns that instead of `summary`. A malformed response after HTTP 200 and timed-out requests are not retried; other transient network errors and HTTP 429/5xx responses may be retried. Each request/response body is capped at 256 KB; the active log and one rotated backup are capped at 10 MB each. Logs may contain OCR text and generated summaries, including text sent to cloud models, so review them before sharing. Foundation Model and Core AI requests do not use Ollama or its request log.

To isolate and replay the latest logged Ollama chat request once, run `python3 Scripts/replay_last_ollama_request.py`. It replays the logged payload without automatic retries, records the response in the interaction log, and reports output length and repeated phrases. Use `--num-predict` to test a lower output cap or `--timeout` to adjust the request timeout.

## UI conventions

Use semantic system colors, SF Symbols, platform-native controls, and standard SwiftUI typography so the interface follows system appearance and accessibility settings. Prefer clear hierarchy, comfortable spacing, concise labels, and resizable layouts over fixed-position designs. Keep shared styling in the design system and build new screens from small, reusable components.
