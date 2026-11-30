# Converter (placeholder name)

A simple Mac file converter. Personal use. Everything stays on this Mac.

## In Xcode

Open `Converter.xcodeproj`, then:

| Key | Does |
|---|---|
| Cmd+R | Build and run |
| Cmd+. | Stop |
| Cmd+B | Build only |

No signing setup is needed ("Sign to Run Locally"). App Sandbox is off.

## From the terminal

Build a release copy at `build/Converter.app` and open it:

```bash
scripts/build-app.sh --open
```

Drag that app to Applications to keep it.

Test the engine:

```bash
swift run EngineCheck
```

## Opening files

Drop files on the window or the Dock icon, press Cmd+O, or use Finder's
**Open With**. Redraw the app icon with `swift scripts/make-icon.swift`.

## Permissions

The first time it saves into Desktop, Documents or Downloads, macOS may ask to
allow access. Click **Allow**. It may ask again after a rebuild.

## Layout

| Path | What it is |
|---|---|
| `Converter.xcodeproj` | The Mac app project |
| `Sources/Converter` | SwiftUI main window |
| `Package.swift` | Describes the engine package the app uses |
| `Sources/ConverterEngine` | All conversion logic, no UI |
| `Sources/EngineCheck` | Engine self-test |
| `Config/Info.plist` | File types the Dock icon accepts |
| `scripts` | Build script and app icon generator |

New files added to `Sources/Converter` appear in Xcode automatically.

For a Java developer: `Engine` is like a class of static service methods, the
`struct`s in `Models.swift` are like records, and `AppModel` is the controller
that the views watch.
