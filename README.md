# AmanMacApp

A native macOS SwiftUI starter for building apps with familiar macOS navigation, system controls, and a reusable design foundation.

## Run

Requires Xcode or the Swift toolchain on macOS 26 or later.

```sh
./scripts/run-macos-app.sh
```

The script builds and launches `.build/AmanMacApp.app` as a native macOS app bundle. `swift run AmanMacApp` compiles and runs the SwiftPM executable directly; it does not package or launch it through macOS Launch Services.

The app script uses a temporary clean Release build and removes its scratch directory when it exits. It also removes duplicate numbered Debug/Release symlinks created by Xcode's SwiftPM integration. After building directly in Xcode, run `./scripts/clean-build-links.sh` to remove any duplicates created since the last app launch; canonical build links and cached products are preserved.

You can also open `Package.swift` in Xcode to build and run the app from the IDE.

## Structure

- `AppShellView` owns the adjustable split layout and top-level section routing.
- `Features` contains focused screens; `Components` contains reusable interface elements.
- `DesignSystem/DesignTokens.swift` is the home for shared layout and visual tokens.

Add a feature by defining its destination in `AppSection`, then implement its view under `Features` and connect it in `AppShellView`.

Large types are split by responsibility into extension files, e.g. `OCRIndexStore+Schema.swift`, `OllamaService+Logging.swift`, and `ProductEditorModel.swift`. Keep files under about 800 lines. CI builds, runs `swift test`, and runs SwiftLint (`.swiftlint.yml`).

User-facing behaviour (importing, browsing, search, knowledge base, language models, logging) is documented in [docs/USER_GUIDE.md](docs/USER_GUIDE.md).

## UI conventions

Use semantic system colors, SF Symbols, platform-native controls, and standard SwiftUI typography so the interface follows system appearance and accessibility settings. Prefer clear hierarchy, comfortable spacing, concise labels, and resizable layouts over fixed-position designs. Keep shared styling in the design system and build new screens from small, reusable components.
