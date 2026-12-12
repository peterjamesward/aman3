# AmanMacApp

A native macOS SwiftUI starter for building apps with familiar macOS navigation, system controls, and a reusable design foundation.

## Run

Requires Xcode or the Swift toolchain on macOS 13 or later.

```sh
./scripts/run-macos-app.sh
```

The script builds and launches `.build/AmanMacApp.app` as a native macOS app bundle. `swift run AmanMacApp` compiles and runs the SwiftPM executable directly; it does not package or launch it through macOS Launch Services.

You can also open `Package.swift` in Xcode to build and run the app from the IDE.

## Structure

- `AppShellView` owns the adjustable split layout and top-level section routing.
- `Features` contains focused screens; `Components` contains reusable interface elements.
- `DesignSystem/DesignTokens.swift` is the home for shared layout and visual tokens.

Add a feature by defining its destination in `AppSection`, then implement its view under `Features` and connect it in `AppShellView`.

The main window uses a native, draggable split view. Its navigation sidebar opens at its minimum width; the content area has its own header and toolbar alongside the unified window title bar and toolbar. Overview reports indexed folder, album, and image counts. Browse provides a resizable two-pane layout with the hierarchy and ordered pages on the left and the selected page on the right. The preview switches between full-size image and OCR text, with matching text highlighted in the image during Search.

Choose **File > Import Photos…** to request read access to Photos and list top-level folders with recursive image counts. Select a folder and choose **Import** to download cloud-only images as needed, recognize text on-device with Vision at full resolution, and store searchable text and OCR bounds in a local SQLite FTS5 index at `~/Library/Application Support/Aman/photos.sqlite`. The index retains Photos asset references, folder and album hierarchy, parsed archive fields, and each image's position in its album. Repeated imports skip already indexed images while refreshing their location and order. Image data is processed in memory and is not copied into the index; Photos items are not modified. Cancelling stops the current PhotoKit request and preserves completed work. Unreadable images are reported with their hierarchy and skipped while the rest of the folder is processed. Existing `ocr-index.json` data is migrated to SQLite on first access. Use **Settings > Storage** to delete all locally imported photo text and index data without changing Photos originals.

Use **Browse** to navigate the imported folder and album hierarchy in page order, or **Search** to find recognized text and inspect matching pages with OCR highlights and their full archive location.

## UI conventions

Use semantic system colors, SF Symbols, platform-native controls, and standard SwiftUI typography so the interface follows system appearance and accessibility settings. Prefer clear hierarchy, comfortable spacing, concise labels, and resizable layouts over fixed-position designs. Keep shared styling in the design system and build new screens from small, reusable components.
