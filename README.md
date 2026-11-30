# Converter (placeholder name)

A simple Mac file converter for personal use. Everything stays on this Mac.
Originals are never overwritten.
After converting, it asks whether to keep or delete the original. Delete means
move to the Trash, and Undo brings it back.

## Install and run

```bash
scripts/install.sh
```

This builds the app, puts it in `~/Applications` and opens it. Run it again
after changing code. In Xcode, open `Converter.xcodeproj` and press **Cmd+R**.

## Using it

Drop files or folders on the window, the Dock icon or the menu bar icon. You can
also click the drop zone, press **Cmd+O**, or press **Shift+Cmd+V** to use what
you copied.

| You drop | Main buttons | Under "More options" |
|---|---|---|
| Photos | PDF, JPEG, email size, searchable PDF, safe to share, rename, hide private parts, all in one PDF | PNG, crop, rotate, size limit, words, formats, before and after |
| PDFs | Email size, searchable, safe to share, hide private parts, pull out pages, join, words | Split, pages as pictures, size limit, rotate, remove password |
| Videos | MP4, GIF, email size, 720p, sound only, safe to share, join | Size limit, crop, HEVC, MOV, MP3, rotate |
| Sound | M4A, MP3, WAV, smaller, safe to share, join | Size limit |
| Text and documents | PDF, Word, plain text, join, e-book | Web page, rich text, Markdown, rename |
| Web page or address | PDF, words | |

Extra, from the window:

- **Recent** (Cmd+Y): earlier work, with Undo. Undo moves new files to the Trash
  or puts old names back.
- **Hover a button** to see the predicted size.

### The wheel

1. Start dragging a file in Finder and keep the mouse button down.
2. Tap **Shift**. The wheel shows the file types it can become.
3. Drop the file on a type. Or let go, then use the arrows and Return.
4. **Open app** (always at the bottom) opens the window with your files loaded.
5. **Esc** closes it.

| You drag | Wheel shows |
|---|---|
| Photos | JPEG, PNG, HEIC, WebP, TIFF, GIF, PDF |
| PDFs | JPEG, PNG, HEIC, TIFF, TXT |
| Videos | MP4, MOV, GIF, M4A, MP3, WAV |
| Sound | M4A, MP3, WAV |
| Text and documents | PDF, DOCX, TXT, RTF, HTML, EPUB, MD |
| Web pages | PDF, TXT |

Mixed files only get **Open app**. The file's own type is left out. Everything else (shrink, safe to share, crop,
recipes) is in the app. Change the key in Settings, Wheel.

### Finder, menu bar, folders, recipes

- Right-click files in Finder, then **Services** (or Quick Actions),
  **Convert with Converter**. If it is missing: System Settings, Keyboard,
  Keyboard Shortcuts, Services, and tick it.
- Menu bar icon: click for the window, right-click for a menu and Quit.
- Settings, **Watched folders**: new files are converted into a `Converted`
  folder inside. Converter must be running.
- Settings, **Recipes**: several steps as one button.
- Settings, **General**: bigger text, open at login, menu bar icon.

## Permissions

- The first time it saves into Desktop, Documents or Downloads, macOS may ask.
  Click **Allow**. It may ask again after a rebuild.
- The wheel is built to need no permission. If it never appears, see the button
  in Settings, Wheel.

## Extra tools

Installed with Homebrew on this Mac: `ffmpeg` (MKV, AVI, WebM, MP3 and more),
`pandoc` (e-books, Markdown to Word) and `cwebp` (saving WebP). Without them the
app still runs, and those choices are hidden or explain what is missing. They are
not bundled inside the app, so another Mac needs them installed too.

## Test

```bash
swift run EngineCheck
```

## Layout

| Path | What it is |
|---|---|
| `Sources/ConverterEngine` | All conversion logic, no windows |
| `Sources/Converter` | SwiftUI window, settings, menu bar |
| `Sources/Converter/Wheel` | The radial wheel |
| `Sources/Converter/Glass.swift` | Colours and the glass look |
| `Sources/EngineCheck` | Engine self-test |
| `Converter.xcodeproj` | The Mac app project |
| `Package.swift` | Describes the engine package the app uses |
| `Config/Info.plist` | Accepted file types and the Finder menu item |
| `scripts` | Build, install and icon scripts |

For a Java developer: `Engine` is like a class of static service methods, a
`struct` is like a record, an `enum` with values (see `Operation`) is like a
sealed interface, and `AppModel` is the controller that the views watch. To add a
new button, add a `Goal` in `Goals.swift`; a new kind of work needs an
`Operation` case and a branch in `Engine.produce`.
