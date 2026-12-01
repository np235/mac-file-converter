# Converter

A native Mac file converter, designed to be easy enough for someone who isn't
technical. Drop a file, pick what you want, done. Everything runs on the Mac, with
no uploads and no cloud services.

<p align="center">
  <img src="docs/screenshots/wheel.webp" width="800" alt="The radial wheel opening and the blue highlight gliding between file types, in light and dark mode">
</p>

<p align="center">
  <img src="docs/screenshots/choose.png" width="800" alt="Choosing a file type or tool after dropping a photo, in light and dark mode">
</p>

<p align="center">
  <img src="docs/screenshots/done.png" width="800" alt="Done screen asking whether to keep the original, in light and dark mode">
</p>

**Built with:** Swift, SwiftUI, AppKit, Image I/O, AVFoundation, PDFKit, WebKit,
Vision. FFmpeg, Pandoc and cwebp add extra formats when installed.

## Highlights

- **Many file types:** photos, PDFs, video, sound, text, documents and web pages.
- **Radial wheel:** tap Shift while dragging a file in Finder, then drop it on the
  type you want. Spring-animated, with a suggested type for each kind of file.
- **Everyday tools:** shrink, combine, read text from pictures, make PDFs
  searchable, crop and rotate, black out private parts, remove hidden details,
  suggest file names.
- **Safe by design:** originals are never overwritten, deleting one is always a
  question (and goes to the Trash), and work can be undone.
- **Fits into macOS:** menu bar icon, Finder right-click item, watched folders,
  multi-step recipes, and a Liquid Glass look on macOS 26 and later.

## How it fits together

One engine, used by both the main window and the wheel.

| Path | What it is |
|---|---|
| `Sources/ConverterEngine` | All conversion logic, as a Swift package with no UI |
| `Sources/Converter` | SwiftUI window, settings, menu bar |
| `Sources/Converter/Wheel` | The radial wheel |
| `Sources/Converter/Glass.swift` | Colours and the glass look |
| `Sources/Converter/AppIcon.icon` | The app icon (Icon Composer) |
| `Sources/EngineCheck` | Engine self-test |
| `Converter.xcodeproj` | The Mac app project |
| `Config/Info.plist` | Accepted file types and the Finder menu item |
| `scripts` | Build and install scripts |
| `docs/screenshots` | Pictures used in this README |

To add a button, add a `Goal` in `Goals.swift` and list it in `Tools.swift`. A new
kind of work needs an `Operation` case and a branch in `Engine.produce`.

## Install and run

Needs an Apple silicon Mac, macOS 13 or later, and Xcode (developed with 27.2).

```bash
scripts/install.sh
```

This builds the app, puts it in `~/Applications` and opens it. You can also open
`Converter.xcodeproj` in Xcode and press **Cmd+R**.

Optional, for more formats:

```bash
brew install ffmpeg pandoc webp
```

`ffmpeg` adds MKV, AVI, WebM, MP3 and more, `pandoc` adds e-books and Markdown to
Word, and `webp` adds saving WebP. Without them the app still runs, and those
choices are hidden or explain what is missing. They are not bundled in the app.

## Test

```bash
swift run EngineCheck
```

359 checks that make real sample files and convert them.

## Using it

Drop files or folders on the window, the Dock icon or the menu bar icon. You can
also click the drop zone, press **Cmd+O**, or press **Shift+Cmd+V** to use what
you copied.

After a drop there are two sections. **Convert to** lists the file types (the same
ones as the wheel). **Tools** lists the other jobs, once each. A row with choices
opens when pressed.

| You drop | Tools |
|---|---|
| Photos | Make it smaller, Combine, Read the words, Crop and rotate, Safe to share, Name it for me |
| PDFs | Make it smaller, Combine, Make it searchable, Pages, Rotate and unlock, Safe to share, Name it for me |
| Videos | Make it smaller, Combine, Crop and rotate, Safe to share |
| Sound | Make it smaller, Combine, Safe to share |
| Text and documents | Combine, Name it for me |
| Web page or address | none, just PDF or TXT |

Combine appears when there is more than one file.

After converting, the app asks whether to keep or delete the original. After
**Undo**, **Back** returns to the same file so you can pick something else, and
**Convert another** starts again.

Also in the window:

- **Recent** (Cmd+Y): earlier work, with Undo. Undo moves new files to the Trash
  or puts old names back.
- **Hover a choice** to see the predicted size.

### The wheel

1. Start dragging a file in Finder and keep the mouse button down.
2. Tap **Shift**. The wheel shows the file types it can become.
3. Drop the file on a type. Or let go, then use the arrows and Return.
4. **Open app** (always at the bottom) opens the window with your files loaded.
5. Click anywhere outside the wheel, or press **Esc**, to close it.

| You drag | Wheel shows | Suggested |
|---|---|---|
| Photos | JPEG, PNG, HEIC, WebP, TIFF, GIF, PDF | JPEG, or PDF if already JPEG |
| PDFs | JPEG, PNG, HEIC, TIFF, TXT | JPEG |
| Videos | MP4, MOV, GIF, M4A, MP3, WAV | MP4, or MP3 if already MP4 |
| Sound | M4A, MP3, WAV | MP3, or M4A if already MP3 |
| Text and documents | PDF, DOCX, TXT, RTF, HTML, EPUB, MD | PDF |
| Web pages | PDF, TXT | PDF |

The file's own type is left out, and mixed files only get **Open app**. The
suggested type is a lighter blue when you hover over it. The trigger key can be
changed in Settings, Wheel.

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

## Known limits

- Built for personal use. It is not sandboxed or notarised, so it isn't an App
  Store app.
- Video crop has preset shapes only.
- PDFs with different passwords can't be joined.
- A PDF with blacked out parts is saved as pictures, so its words can't be
  selected.
- GIFs use the first 30 seconds at most.
