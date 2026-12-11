# Converter

A native Mac file converter, designed to be easy enough for someone who isn't
technical. Drop a file, pick what you want, done. Everything runs on the Mac, with
no uploads and no cloud services.

### Drag a file, tap Shift

<p align="center">
  <img src="docs/screenshots/wheel.webp" width="800" alt="The file type wheel: the blue holds on to each slice, stretches, then snaps to the next, with Open app in the middle, in light and dark mode">
</p>

### Or tap Command for file actions

<p align="center">
  <img src="docs/screenshots/actions.webp" width="800" alt="The file actions wheel moving over Cut, Copy, Move, Copy Path, Terminal and AirDrop, in light and dark mode">
</p>

### Or use the window

<p align="center">
  <img src="docs/screenshots/app.webp" width="800" alt="Dropping a photo on the window, choosing JPEG and the finished screen, in light and dark mode">
</p>

<p align="center">
  <img src="docs/screenshots/choose.png" width="800" alt="The file types and tools offered for a photo, in light and dark mode">
</p>

### Make it yours

<p align="center">
  <img src="docs/screenshots/wheels.png" width="800" alt="Settings for the two wheels: their keys and which types each shows, in light and dark mode">
</p>

<p align="center">
  <img src="docs/screenshots/sounds.png" width="800" alt="Settings for sounds: a switch, sound and volume for each moment, in light and dark mode">
</p>

<sub>Recorded from the app itself with a scripted pointer and a made-up picture. The clips are silent; the app plays quiet sounds.</sub>

**Built with:** Swift, SwiftUI, AppKit, Image I/O, AVFoundation, PDFKit, WebKit,
Vision. FFmpeg, Pandoc and cwebp add extra formats when installed.

## Highlights

- **635 conversions between 48 file types:** photos, PDFs, video, sound, text,
  documents, spreadsheets and web pages. Each pair of types is counted once, and every one is
  tested on a real file. (That total is with FFmpeg, Pandoc and cwebp installed.
  Settings, General shows the number for your Mac.)
- **Two radial wheels:** while dragging a file in Finder, tap Shift to pick a file
  type, or Command for file actions (AirDrop, Cut, Copy, Move, Copy Path, Terminal).
  Spring-animated, with a suggested type for each kind of file.
- **Feels good to use:** each wheel slice is its own tile, and the blue holds on
  and stretches after the pointer before snapping to the next one,
  buttons sink in when pressed, and quiet sounds play. Each moment (wheel hover,
  wheel choice, wheel opening, button hover, button press, done) has its own
  switch, sound (18 to pick from) and volume.
- **Everyday tools:** shrink, combine, read text from pictures, make PDFs
  searchable, crop and rotate, black out private parts, remove hidden details,
  suggest file names.
- **Safe by design:** originals are never overwritten, deleting one is always a
  question (and goes to the Trash), and work can be undone.
- **Fits into macOS:** menu bar icon, Finder right-click item, watched folders,
  multi-step recipes, and a Liquid Glass look on macOS 26 and later.

## How it fits together

One engine, used by the main window and both wheels.

| Path | What it is |
|---|---|
| `Sources/ConverterEngine` | All conversion logic, as a Swift package with no UI |
| `Sources/Converter` | SwiftUI window, settings, menu bar |
| `Sources/Converter/Wheel` | The two radial wheels |
| `Sources/Converter/Feel.swift`, `Sounds.swift` | Button feel and sounds |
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

This builds the app, puts it in `/Applications` and opens it. You can also open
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

Over 1,200 checks that make real sample files and convert them, including every one
of the 635 conversions and the file actions. A stress group (`--only=stress`) pushes
it hard: 150 files at once, an 8000 × 6000 picture, a 200 page PDF, a 50,000 row
spreadsheet, a 60 second video, eight jobs at the same time, odd names, damaged files,
a file deleted mid-batch, and moving 100 files into a folder with clashing names.

## Using it

Drop files or folders on the window, the Dock icon or the menu bar icon. You can
also click the drop zone, press **Cmd+O**, or press **Shift+Cmd+V** to use what
you copied.

After a drop there are two sections. **Convert to** lists every file type on offer
(the wheel shows eight of them). **Tools** lists the other jobs, once each. A row
with choices opens when pressed.

| You drop | Tools |
|---|---|
| Photos | Make it smaller, Combine, Read the words, Crop and rotate, Safe to share, Name it for me |
| PDFs | Make it smaller, Combine, Make it searchable, Pages, Rotate and unlock, Safe to share, Name it for me |
| Videos | Make it smaller, Combine, Crop and rotate, Safe to share |
| Sound | Make it smaller, Combine, Safe to share |
| Text and documents | Combine, Name it for me |
| Spreadsheets | none, just Convert to |
| Web page or address | none, just Convert to |

Combine appears when there is more than one file. Every drop also gets a
**File actions** row: AirDrop, Cut, Copy, Move, Copy Path and Terminal.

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
4. **Open app** is the middle of the wheel. It opens the window with your files loaded.
5. Click anywhere outside the wheel, or press **Esc**, to close it.

| You drag | Wheel shows (the usual 8) | Also in the window | Suggested |
|---|---|---|---|
| Photos | JPEG, PNG, HEIC, WebP, TIFF, GIF, PDF, AVIF | BMP, ICO, JP2 (JPEG 2000), ICNS, TGA, and TXT, DOCX, MD (reads the words) | JPEG, or PDF if already JPEG |
| PDFs | JPEG, PNG, DOCX, TXT, PPTX, XLSX, EPUB, MD | HEIC, TIFF, WebP, HTML, RTF, ODT, CSV | JPEG |
| Videos | MP4, MOV, GIF, MP3, M4A, WAV, MKV, WebM | AVI, FLAC, AAC, OGG, OPUS, AIFF, animated WebP, PNG or JPEG still | MP4, or MP3 if already MP4 |
| Sound | MP3, M4A, WAV, FLAC, AAC, AIFF, OGG, OPUS | ALAC, CAF, WMA | MP3, or M4A if already MP3 |
| Text and documents | PDF, DOCX, TXT, RTF, HTML, EPUB, MD, ODT | PPTX, PNG, JPEG | PDF |
| Spreadsheets (XLSX, CSV, TSV) | XLSX, CSV, PDF, HTML, JSON, TSV, MD, DOCX | TXT, ODT, RTF, EPUB, PPTX, PNG, JPEG | XLSX, or CSV if already XLSX |
| Web pages | PDF, PNG, JPEG, TXT, DOCX, MD, EPUB, ODT | RTF, and HTML for addresses | PDF |

The wheel shows up to eight types around **Open app** in the middle. The file's
own type is left out, and mixed files only get **Open app**. The suggested type is
a lighter blue when you hover over it. Settings, Wheels lets you choose which
types each kind of file shows.

Photos can also come from AVIF, JPEG 2000, ICO, ICNS, TGA and SVG. Videos can come
from MKV, WebM and AVI, and sound from FLAC, AIFF and OPUS (with FFmpeg).

Some conversions are simpler than the original:

- PDF to Word, ODT, RTF and HTML keeps the words and basic styling, not the exact
  layout. Scanned pages are read with text recognition.
- PDF to Excel, CSV and JSON puts each line in a row, split where the PDF has
  columns.
- PDF to PowerPoint makes one picture slide per page.
- Mac icons (ICNS) are at most 512 pixels. CAF sound is lossless (Apple Lossless).
- Pages, Keynote and Numbers are not supported.

### The file actions wheel

Tap **Command** instead of Shift while dragging. It works on anything, including
folders and files that can't be converted.

| Slice | What it does |
|---|---|
| AirDrop | Opens the AirDrop picker |
| Cut | Puts the files on the clipboard to be moved. Nothing moves until you paste |
| Copy | Copies the files, ready to paste in Finder with Cmd+V |
| Move | Asks for a folder, then moves them there. Nothing is replaced, and it can be undone in Recent |
| Copy Path | Copies the full path, one per line |
| Terminal | Opens the folder in Terminal (or iTerm2, chosen in Settings) |

**Cut and paste, like on Windows.** Select files in Finder and press **Cmd+X**, or
drag one onto **Cut** on the wheel. A strip at the bottom of the screen shows what
is cut. Open a folder, then press **Cmd+V** or right-click and choose **Paste
Item**: the file moves, and Cmd+Z puts it back. Copying anything else, or pressing
**Cancel** on the strip, forgets the cut. Cmd+X can be switched off in Settings,
Wheels, and still cuts words as usual while you rename or search.

Finder has no Cut of its own, so this needs Converter switched on in System
Settings, Privacy & Security, **Device Control and Data Access** (called
**Accessibility** before macOS 27). Settings, Wheels has a button that takes you
there. Converter needs to be running.

To save copied text or a picture as a file, right-click a folder and choose
**Services**, **Paste Here with Converter**. Nothing is replaced.

Tapping the other key swaps between the two wheels. Both keys can be changed in
Settings, Wheels, and the two can never be the same key.

### Finder, menu bar, folders, recipes

- Right-click files in Finder, then **Services** (or Quick Actions),
  **Convert with Converter**. If it is missing: System Settings, Keyboard,
  Keyboard Shortcuts, Services, and tick it.
- Menu bar icon: click for the window, right-click for a menu and Quit.
- Settings, **Watched folders**: new files are converted into a `Converted`
  folder inside. Converter must be running.
- Settings, **Recipes**: several steps as one button.
- Settings, **Wheels**: turn each wheel on or off, pick its key, and choose
  which types the file type wheel shows for each kind of file.
- Settings, **Sounds**: one row per moment, each with its own switch, sound,
  preview and volume. They stay silent when the Mac is muted or interface sounds
  are off.
- Settings, **General**: bigger text, open at login, menu bar icon.

## Permissions

- The first time it saves into Desktop, Documents or Downloads, macOS may ask.
  Click **Allow**. It may ask again after a rebuild.
- The wheel is built to need no permission. If it never appears, see the button
  in Settings, Wheels.
- Cut and paste need that same access. With Cmd+X switched on, Converter watches
  key presses while it runs and acts only on Cmd+X and Cmd+V in Finder; clicks are
  looked at only while a cut is waiting. Nothing is recorded. After a rebuild you may need
  to remove it from that list and add it again.

## Known limits

- Right-click **Paste Item** moves cut files only when Finder is in English.
- Built for personal use. It is not sandboxed or notarised, so it isn't an App
  Store app.
- Video crop has preset shapes only.
- PDFs with different passwords can't be joined.
- A PDF with blacked out parts is saved as pictures, so its words can't be
  selected.
- GIFs use the first 30 seconds at most.
