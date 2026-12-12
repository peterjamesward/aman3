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

The main window uses a native, draggable split view. Its views list and detail area each have their own header and toolbar controls, in addition to the unified window title bar and toolbar. Add or replace destinations in `AppSection` and the detail switch in `AppShellView` to define your app's view variants.

Choose **File > Import Photos…** to request read access to Photos and list top-level folders with recursive image counts. This is a preview only; it does not import or modify library items.

## UI conventions

Use semantic system colors, SF Symbols, platform-native controls, and standard SwiftUI typography so the interface follows system appearance and accessibility settings. Prefer clear hierarchy, comfortable spacing, concise labels, and resizable layouts over fixed-position designs. Keep shared styling in the design system and build new screens from small, reusable components.
