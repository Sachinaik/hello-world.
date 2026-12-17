# DanskLens

A hands-free, real-time **Danish → English** live camera translator and persistent
vocabulary / grocery logger for iPhone.

Built for iPhone 15 Pro Max, iOS 18+ (runs unchanged on later iOS versions).
Swift + SwiftUI, MVVM, no third-party dependencies.

---

## What it does

Open the app and you are already scanning — no shutter, no "start" button.
Point it at a Danish carton, shelf label or sign and English translations appear
as high-contrast pills pinned to the text. Words you look at for a moment and a
half are logged automatically into one master spreadsheet that keeps growing
over months of shopping.

| | |
|---|---|
| **Live overlay** | `AVFoundation` capture → Vision `da-DK` text recognition → translation pills drawn on the detected bounding boxes |
| **No flicker** | Frame-to-frame tracking with box smoothing, a grace period for dropped frames, Danish digraph folding and a per-phrase spelling vote |
| **Freeze Frame** | Big thumb-reachable button pauses the feed and runs a second, finer OCR pass for dense ingredient lists |
| **One-handed** | Every control sits in the bottom third; pinch to zoom; flashlight for dim shelves; tap anywhere to focus |
| **Offline translation** | Apple's `Translation` framework (`TranslationSession`), with a one-tap prompt to download the Danish language pack |
| **Fallbacks** | Optional DeepL / Google Cloud API, plus a bundled ~200-word Danish grocery glossary |
| **Smart Auto-Save** | Logs a phrase only after it holds still for ~1.5 s, then de-duplicates against what is already in the sheet |
| **Tap-to-Save** | Tap any pill to log it immediately |
| **One master sheet** | `DanskLens_Master_Log.xlsx` in iCloud Drive / Files — the same file, appended to, trip after trip |
| **History & Sheet** | Search, filter by date and category, fix a translation, delete a mis-scan, export / share at any time |
| **Action Button** | `OpenCameraIntent` App Shortcut launches straight into live scanning |

---

## Opening it in Xcode

```bash
open DanskLens/DanskLens.xcodeproj
```

1. Select the **DanskLens** target → **Signing & Capabilities**.
2. Pick your Team. Change **Bundle Identifier** from `com.example.DanskLens` to
   something of your own (e.g. `com.yourname.DanskLens`).
3. Choose your iPhone as the run destination and press ⌘R.

**Run it on a real device.** The Simulator has no camera, and the Translation
framework cannot download language packs there — in the Simulator the app falls
back to the bundled glossary, which is enough to see the UI but not the real
thing.

The project uses Xcode 16's *file-system synchronized groups*: the `DanskLens/`
folder **is** the target's source list. Add a `.swift` file to any subfolder and
it compiles — there is no file list in the project to keep in sync.

### Minimum requirements

| | |
|---|---|
| Deployment target | iOS 18.0 |
| Xcode | 16.0 or newer |
| Devices | iPhone (portrait only) |
| Swift language mode | 5 (`SWIFT_STRICT_CONCURRENCY = minimal`) |

### Prefer to generate the project?

`project.yml` is included for [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
cd DanskLens && xcodegen
```

---

## Info.plist / permissions

Camera access is mandatory — without it the app shows a "Camera access is off"
screen with a link to Settings.

The keys live in `Config/Info.plist`, which is merged with Xcode's generated
plist (`GENERATE_INFOPLIST_FILE = YES` + `INFOPLIST_FILE = Config/Info.plist`).
If you are porting these files into an existing project, this is the minimum you
need:

```xml
<key>NSCameraUsageDescription</key>
<string>DanskLens uses the camera to read Danish text on labels and signs and show the English translation on screen.</string>

<key>UISupportedInterfaceOrientations</key>
<array>
    <string>UIInterfaceOrientationPortrait</string>
</array>

<!-- Makes DanskLens_Master_Log.xlsx visible in Files > On My iPhone > DanskLens -->
<key>UIFileSharingEnabled</key>
<true/>
<key>LSSupportsOpeningDocumentsInPlace</key>
<true/>
```

`NSPhotoLibraryUsageDescription` is **not** needed: nothing is written to the
photo library.

### Optional: iCloud Drive

Out of the box the master sheet lives in the app's local Documents folder, which
is already visible in the Files app. To put it in iCloud Drive instead:

1. **Signing & Capabilities → + Capability → iCloud → iCloud Documents.**
2. Add the container `iCloud.<your.bundle.id>`.
3. Update the `NSUbiquitousContainers` key in `Config/Info.plist` to match that
   container identifier.
4. Set **Build Settings → Code Signing Entitlements** to
   `Config/DanskLens.entitlements` (edit the container ids in that file first).

`ExcelExporter` detects the ubiquity container at launch and falls back to local
Documents automatically, so the app works either way with no code change.

---

## Architecture

```
DanskLens/
├── App/            DanskLensApp, RootView, AppNavigator
├── Models/         ScanEntry (SwiftData), ItemCategory, LoggingMode,
│                   TrackedPhrase, OverlayItem
├── Camera/         CameraController (AVCaptureSession, zoom, torch, focus,
│                   freeze), FrameGate, CameraPreviewView, TextTracker
├── Services/       OCRService, TranslationService (protocol),
│                   AppleTranslationService, RemoteTranslationService,
│                   TranslationCoordinator, TranslationCache, BuiltInGlossary,
│                   CategoryClassifier, StorageManager, ExcelExporter,
│                   ZipArchiveWriter, KeychainStore, Haptics, AppSettings
├── ViewModels/     CameraViewModel
├── Views/          LiveCameraView, OverlayPill, CameraControlBar, HistoryView,
│                   EntryDetailView, SettingsView, ShareSheet
└── Intents/        OpenCameraIntent, OpenHistoryIntent, DanskLensShortcuts
```

### The live pipeline

```
AVCaptureVideoDataOutput
   └─ FrameGate            rate-limits to ~6 fps, one frame in flight at a time,
      │                    retains the newest buffer for Freeze Frame
      └─ OCRService        VNRecognizeTextRequest, recognitionLanguages ["da-DK","en-US"]
         └─ TextTracker    match → smooth → vote → stability timer
            ├─ TranslationCoordinator   cache → glossary → Apple → API → glossary
            └─ CameraViewModel
               ├─ overlays                 Vision rect → preview-layer rect
               └─ StorageManager.log(...)  de-duplicating upsert + haptic
```

The capture connection is rotated to portrait (`videoRotationAngle = 90`), so
buffers arrive upright, Vision runs with `.up` orientation, and normalised boxes
convert straight through
`AVCaptureVideoPreviewLayer.layerRectConverted(fromMetadataOutputRect:)` —
which means the overlay stays correct under `resizeAspectFill` cropping and
under pinch zoom.

### Why Vision and not `DataScannerViewController`

`DataScannerViewController` is excellent for "tap an item to capture it", but it
owns its own camera UI and highlight chrome. DanskLens needs per-frame bounding
boxes to draw its own translation pills, its own stability timer for auto-save,
and explicit control over throttling. `VNRecognizeTextRequest` gives all three.
The OCR layer is behind `OCRService`, so swapping engines is a contained change.

### Anti-flicker, in detail

Raw OCR is noisy in three different ways, and each one has a specific
countermeasure in `TextTracker`:

| Problem | Countermeasure |
|---|---|
| Boxes wobble a few percent per frame | Exponential moving average (`smoothing = 0.35`) |
| A line drops out for a frame or two | Grace period — a track survives `graceFrames = 6` misses |
| Æ/Ø/Å flip to AE/OE/AA between frames | Identity is the **folded** text, so both are one pill |
| A single frame misreads a character | Per-phrase vote; the most-seen spelling wins and is what reaches the sheet |
| Auto-save timer restarting on noise | `stableSince` resets only on real movement or a real change of wording |

### Smart Auto-Save rules

A phrase is logged automatically only when **all** of these hold:

1. Mode is Smart Auto-Save (the default).
2. It has been stable for `stabilitySeconds` (default 1.5 s, adjustable 0.5–4 s).
3. It has a translation — an untranslated Danish row is noise, so it is skipped.
4. It has not already been logged this session.
5. It is at least `minimumCharacters` long (default 2).

Then `StorageManager.log(...)` upserts: if the normalised Danish text already
exists, `Times Scanned` is incremented and `Last Seen` updated instead of adding
a duplicate row.

---

## The master spreadsheet

**Columns:** `Date Added` · `Last Seen` · `Danish Text` · `English Translation` ·
`Category` · `Times Scanned` · `Location/Store` · `Notes`

Two files, same folder (iCloud Drive › DanskLens, or On My iPhone › DanskLens):

- **`DanskLens_Master_Log.xlsx`** — a real Office Open XML workbook written by
  `ExcelExporter` + `ZipArchiveWriter` with no third-party library: frozen
  header row, auto-filter, column widths, real date cells and a numeric
  `Times Scanned`. It is **regenerated into the same path** on every export.
- **`DanskLens_Master_Log.csv`** — UTF-8 **with BOM** (so Excel renders æ ø å
  correctly on Windows), CRLF line endings, appended row by row as you shop.

### Why regenerate the .xlsx instead of appending to it?

SwiftData is the source of truth. An `.xlsx` is a ZIP of XML parts, so a genuine
append means rewriting those parts anyway — and regenerating is what lets a
translation you corrected or a mis-scan you deleted in History actually show up.
The result is still a single file at a single path that gains rows over months,
never a pile of `DanskLens_Master_Log (3).xlsx`. The CSV covers the other half:
it is appended immediately on every save, so a crash mid-trip still leaves
today's words on disk.

---

## Translation engines

`TranslationService` is the seam:

```swift
protocol TranslationService: Sendable {
    var identifier: String { get }
    func isAvailable() async -> Bool
    func translate(_ texts: [String]) async throws -> [String: String]
    func prepare() async throws
}
```

`TranslationCoordinator` tries, in order:

1. **Persistent cache** — `TranslationCache`, a JSON file keyed on the
   normalised phrase, seeded at launch from existing database rows. A word seen
   last week translates with zero latency today.
2. **Bundled glossary** — exact matches only, for the words every shopping trip
   contains.
3. **Apple on-device** — `TranslationSession`, fully offline, free.
4. **API fallback** — DeepL Free / DeepL Pro / Google Cloud Translation, if you
   configured one.
5. **Glossary, word by word** — a last-resort gloss for compound labels.

### How the Apple session is managed

Apple only vends a `TranslationSession` inside SwiftUI's `.translationTask`
closure, and only for as long as that closure is running. `LiveCameraView`
therefore keeps the closure alive for the whole screen:

```swift
.translationTask(engine.configuration) { session in
    await engine.run(with: session)
}
```

`AppleTranslationEngine.run(with:)` then pumps queued batches through that
session until the view goes away. Callers just `await` through the protocol and
never see any of it. Jobs still queued when the session ends are failed
explicitly, so the coordinator falls through to the next engine rather than
leaving a caller suspended forever.

### Adding an API key

Settings → *Network fallback* → pick a provider → paste the key → **Save key to
Keychain**. The key is stored with `SecItemAdd` under the service `DanskLens`.
It is never written to `UserDefaults`, the spreadsheet, or a log.

---

## Tuning

Everything below is in Settings, or as a constant if you want a different default:

| Setting | Default | Where |
|---|---|---|
| Logging mode | Smart Auto-Save | Settings, or the pill on the camera screen |
| Stability threshold | 1.5 s | Settings |
| Minimum phrase length | 2 characters | Settings |
| Maximum pills on screen | 12 | Settings |
| Frame rate for OCR | 6 fps | `CameraViewModel.onAppear` → `frameGate.minimumInterval` |
| Box smoothing | 0.35 | `TextTracker.smoothing` |
| Dropped-frame grace | 6 frames | `TextTracker.graceFrames` |
| Zoom range | 1×–8× of the main lens | `CameraController.configure()` |

---

## Notes and limitations

- **Portrait only**, deliberately: the control layout assumes a one-handed grip.
- **Danish OCR support** is checked at launch via
  `VNRecognizeTextRequest.supportedRecognitionLanguages`; if a device cannot do
  `da-DK` the app says so on screen rather than silently recognising English.
- **iCloud sign-in mid-session** is not picked up until the next launch — the
  ubiquity container is resolved once, because that call is slow enough that it
  should not run on the main thread repeatedly.
- **SwiftData is not CloudKit-synced.** `ScanEntry.danishKey` uses
  `@Attribute(.unique)`, which CloudKit sync does not allow. The spreadsheet in
  iCloud Drive is the cross-device story; add CloudKit only if you are ready to
  replace unique-constraint de-duplication with a fetch-and-merge.
- **Control Center / Lock Screen controls** (iOS 18 `ControlWidget`) need a
  separate widget extension target. The Action Button works today through the
  App Shortcut, with no extra target.
- There is **no test target**; the project is deliberately a single app target.
  The tracker, exporter and dedup logic are pure functions, so they are
  straightforward to cover if you add one.
