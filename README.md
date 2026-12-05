# PhotoForge

An iPhone and iPad app for photographers who keep their negatives on a NAS.

PhotoForge does six things:

1. **RAW denoising with RawForge, exported as 16-bit linear DNG.** Batch import RAW files from Files, Apple Photos, Local folders, external drives, or NAS servers, pick one of the four TreeNet denoisers (`TreeNetDenoise`, `TreeNetDenoiseLight`, `TreeNetDenoiseSuperLight`, `TreeNetDenoiseHeavy`), tune denoise strength and manual ISO conditioning with a fast 1:1 live single-tile preview, keep queue state across app relaunches, compare before/after with an interactive split slider or hold-to-preview loupe, and export uncompressed 16-bit LinearRaw DNG files (preserving EXIF, lens info, GPS, and XMP metadata/sidecars) to `Files → Exports`, a custom local folder, an external drive, or a NAS server.
2. **Network storage.** Browse and transfer files over SMB (SMB2/3), FTP / FTPS (Explicit `AUTH TLS` and Implicit TLS), SFTP (password or SSH private key auth with on-device Ed25519 key generation), and WebDAV, with credentials and SSH keys kept in the iOS keychain, plus a cached thumbnail grid for NAS photo folders.
3. **Fast file management, quick adjustments & iPad Pro culling.** Browse, rename, copy, move and delete files in local storage, external drives and network servers, with a destination picker, progress reporting, live RGB histogram, highlight/shadow clipping, and focus-peaking overlays, synchronized zoom/pan 1:1 comparison, non-destructive exposure/white-balance/tone/straighten/crop adjustments with Copy/Paste and adjusted JPEG export, plus an adaptive iPad Pro workspace with bottom thumbnail filmstrip and hardware keyboard shortcuts.
4. **Incremental backup, presets & smart sync.** Save reusable backup/move presets for one-tap scans, back up or move chosen files and folders between the device, external drives and NAS servers with live throughput (MB/s) and ETA, resumable partial uploads on SFTP and SMB, and optional smart sync rules to update changed sidecars (`.xmp`, `.gpx`, `.json`, `.csv`) or modified files.
5. **Motorsport photo workflow.** Organize race weekends by event and session, import and deduplicate photos from Files or directly from a mounted camera card/drive (`/DCIM`), import CSV/JSON race entry lists for driver/class auto-fill, cull with ratings and color labels, compare frames with synced zoom, tag drivers/cars/trackside positions, batch rename, write XMP sidecars (including Adobe Camera Raw `crs:*` adjustments), queue keepers directly for denoising, and make SHA-256-verified copies to two destinations. Also supports iOS Shortcuts (`Queue RAW Photos for Denoise`, `Import Photos to Motorsport Session`, `Open Motorsport Workflow`, `Open Gear Checklist`) and Open-In file handoff.
6. **Gear planner & packing checklist.** Maintain a master **Gear Locker** inventory and browse a built-in, editable **Gear Database** (Sony mirrorless bodies from the original α7 through the α7R VI and α1 II, Sony/Tamron/Sigma E-mount lenses, batteries, Sony & Lexar memory cards, PGYTECH CreateMate card readers, and Apple iPads from 2019 through 2026 under **Tablets & iPads**); search and filter both the database and locker by brand, lens mount, focal length, aperture, filter thread, OSS, MP count, burst fps, storage size, card type/interface/speed (UHS-I, UHS-II, CFexpress 2.0/4.0), battery mAh/Wh, chipset, port interface, and max weight; record category-specific and custom specs; create shoot packing lists from templates or Motorsport events; track packed progress, bag weight, total card capacity, total battery/power-bank/iPad Wh, and unpacked essentials; and export/import gear plans as JSON.

Open **Settings** from the gear button on any main tab to choose a color theme, set an accent color, and personalize the app background with a photo, opacity, and blur controls. The same menu includes **Clear App Cache**; it clears cached thumbnails, loaded denoising models, external-drive indexes, and network responses while preserving imported photos, exports, motorsport events and sessions, gear checklists, backup presets, server profiles, and credentials. **Clear Exported Files** removes the contents of `Files → Exports` while preserving the folder, imported photos, Motorsport data, and backup copies.

## Gear planner

Open the **Gear** tab to manage your **Gear Locker**, browse or customize the preloaded **Database** (covering Sony mirrorless cameras from α7 to α7R VI / α1 II, Sony / Tamron / Sigma E-mount lenses, batteries, Sony & Lexar CFexpress Type A/B, SDXC, and microSDXC memory cards, PGYTECH CreateMate card readers, and Apple iPads from 2019 through 2026 under **Tablets & iPads**), build reusable **Templates** (*Motorsport Trackside*, *Night & Low-Light Shoot*, *Travel Light*, or custom kits), and organize per-shoot **Packing Lists**. Both the **Database** and **Gear Locker** support multi-attribute search and filtering—by brand, lens mount, prime/zoom, focal length range, aperture, filter thread, OSS, camera MP count and burst fps, storage size (GB/TB), card type, card interface (UHS-I, UHS-II, CFexpress 2.0/4.0), card read/write speeds, battery mAh/Wh, chipset, port interface, max weight, and locker essentials. Every item in the database, locker, or checklist supports detailed technical specs with full editing, reset-to-default for built-in entries, and custom entry creation. Link any checklist to a Motorsport event (or jump straight from **Motorsport → Gear Checklist**) to track packed items, missing essentials, total bag weight, card capacity, and power capacity before leaving for the track, then duplicate checklists, unpack in one tap, share spec-enriched text summaries, or export/import JSON snapshots between devices.

## Motorsport workflow

Open **Motorsport** to create an event with a start and end date, then add sessions such as Practice, Qualifying, and Race. Existing events keep their saved date and display as single-day events until an end date is set. Edit events and sessions from their selectors; events whose final day has passed move automatically into the **Archive** menu. Deleting an event or session removes its photos from PhotoForge's Motorsport library and associated local annotations; deleting an event also removes its GPX, map pins, and camera-clock settings. External backup copies are not affected. Import RAW or JPEG files from Files or ingest directly from a mounted external drive/card (`/DCIM`) via **Ingest from Mounted Drive / Card**; PhotoForge checks for content duplicates across the Motorsport library and asks whether to skip or include them. Imports are copy-only: each source is rechecked, copied through a hidden partial file, and SHA-256 verified before it appears in the library without modifying or deleting card originals. Review with rating and color-label filters, reject flags, searchable driver/car/class/position tags, and side-by-side comparison. Quick Review supports swipe/navigation, keyboard shortcuts, and direct rating, reject, and color-label controls. Save reusable metadata presets for repeated driver/car tags. Batch rename previews the generated names and blocks collisions; XMP sidecars carry event/session and motorsport tags, ratings, color labels, reject status, and any non-destructive `crs:*` adjustments. Verified backup writes current XMP sidecars before copying the session.

The **Motorsport profile** section exports a JSON profile containing all events and sessions, their photo annotations, trackside pins, GPX routes, and camera-clock offsets. Import the profile on another device to add events and merge matching IDs; local-only events, sessions, annotations, pins, and offsets are preserved. Photos themselves are not included.

The event-scoped **Trackside Map** stores named position pins and can suggest a nearby pin from a photo's GPS or its timestamp-matched GPX point. Suggestions within 250 meters require an explicit apply action. The map shows per-position photo counts and opens a thumbnail review of tagged or nearby photos. Import GPX tracks from the map or the event's photo-review screen; tracks and pins are kept separate for each event. GPX files with coordinates but no timestamps still display their route on the map, but cannot be used for time-based photo matching. Import a CSV or JSON **Entry List** per event (supporting merge or replace) to browse the roster, auto-fill driver and class from car numbers in the tag editor, and match Car Number Suggestions against the weekend's cars. Use **Denoise Keepers (4★+ RAWs)** or **Denoise Selected RAWs** to send Motorsport RAWs directly to the Denoise queue along with their Motorsport XMP metadata. **Burst Assist** groups nearby frames using an adjustable capture-time gap and ranks them using preview sharpness, clipped highlights/shadows, and an advisory center-versus-edge motion cue. Its suggestions never change ratings or reject flags. The Motorsport overflow menu contains **Camera Settings**, which summarizes camera, lens, shutter speed, aperture, focal length, and ISO from EXIF with keeper/reject counts, and **Car Number Suggestions**, which runs on-device text recognition on selected photos and requires the photographer to confirm every tag. **Camera Clock** stores a manual time correction per event and camera, previews corrected GPX matches, and leaves original photos and EXIF untouched. For supported newer Sony bodies, its guide opens the Creators' App App Store page and official GPS/time setup instructions; older compatible bodies may use Imaging Edge Mobile. PhotoForge itself does not pair with Sony cameras. When body serial data is missing, manual correction is grouped by camera make/model; photos without camera identity share an event fallback.

Choose two different backup destinations to copy the session under `Motorsport/<event>/<session>`. Each new copy is written as a hidden partial file, SHA-256 checked against the source, then renamed into place. Local, external-drive, SFTP, and SMB copies verify existing partial prefixes and resume interrupted transfers; plain FTP and WebDAV uploads restart from byte 0. A matching existing file is verified and skipped; a same-name file with different contents is left untouched and reported.

The Motorsport and Files photo-review screens share local ratings, reject flags, event/track/session, driver, car-number, corner annotations, and non-destructive adjustments. Motorsport-only color labels and car-class tags remain in the event catalog.

## Back up and move

Open the **Transfer** tab and choose **Back Up** or **Move** (or tap a **Saved Preset** to load and scan in one tap):

1. Under **Back up from** / **Move from**, choose this device, an external drive or a server, then tap **Choose Files and Folders** and tick what to transfer. A ticked folder includes everything inside it.
2. Under **Back up to** / **Move to**, choose the destination device and folder.
3. Choose a **Sync rule**: **Missing files only** (default), **Update changed sidecars** (overwrites modified `.xmp`/`.gpx`/`.json`/`.csv` files while skipping media), or **Update all modified files**.
4. Tap **Scan** (or **Save Current Setup as Preset**). PhotoForge walks the selection and compares it with the destination, listing each destination folder once.
5. Tap **Back Up** or **Move** to transfer the planned files with live transfer speed and ETA. Folders that don't exist yet are created.

Each selected item goes into the destination folder under its own name, so backing up `DCIM` to `NAS:/Backups` fills `NAS:/Backups/DCIM/…`. Files are written under a hidden `.name.photoforge-partial` name and renamed once complete, so an interrupted run never leaves a truncated file that the next scan would treat as already there. Hidden files are skipped, and existing files are only replaced when an explicit update sync rule detects a changed size or newer modification timestamp. Keep the app open while a transfer runs; the screen stays awake until it finishes.

Turn on **Verify transferred files (SHA-256)** before scanning to compare each completed copy with its source. A mismatch or read-back failure is reported as an error and the destination copy is removed; for Move, the source is kept unless verification succeeds.

**Move** asks for confirmation, then:

- Within one device or server (for example two folders on the same SSD or NAS), each file is renamed into place, which is instant.
- Between devices, each file is copied as above and the original is deleted only after its copy is complete. If the copy succeeds but the original can't be deleted, the file is listed under **Needs attention**.
- Files that were already at the destination are skipped and stay in the source, like Finder's **Skip**.
- Afterwards, the moved folders are created at the destination (so empty folders come along too) and source folders the move left empty are removed. Folders that still hold skipped or hidden files are kept, and a device's top folder or an SMB share is never removed.

The **Move** action in the Files browser still moves single files directly; use **Transfer → Move** for folders and anything going to or from a NAS.

Tap a supported photo in the browser to review its preview and capture metadata, assign a 1–5 star rating or reject flag, make non-destructive adjustments (Exposure, Temp, Tint, Highlights, Shadows, Contrast, Saturation, Straighten, Crop Aspect) with Copy/Paste and adjusted JPEG export, and add event, track, session/lap, car number, driver, and corner tags. On iPad, Photo Review opens in a split workspace with a scrollable bottom thumbnail filmstrip and hardware keyboard shortcuts (`←`/`→`, `1`–`5`, `0`, `X`, `H`, `C`, `F`, `A`, `Z`/`Space`, `D`, `⌘S`). Import a GPX file from the photo review to show its route and match the photo to a track point within ten seconds of its capture time. After saving a review, Search in Files also matches those tags and the displayed capture details. These annotations are kept in PhotoForge's private on-device catalog; they do not modify photo files or automatically sync to another device. In Select mode, choose photos and use **Batch Rename Photos** to apply a numbered prefix while preserving extensions, or choose **Compare Selected Photos** for a side-by-side burst check. Choose **Import by Capture Date** in the browser menu to organize picked photos into dated folders.

The app is written in SwiftUI, has no analytics and does all inference on device.

## Architecture

```
PhotoForge/
  App/                  SwiftUI entry point, tabs, and App Intents
  Core/Pipeline/        RAW decode, tiled Core ML inference, planar buffers, non-destructive adjustments
  Core/DNG/             16-bit LinearRaw DNG writer (TIFF container, pure Swift)
  Core/DenoiseQueue     Batch queue, persistence, progress, cancellation, Photos RAW import
  Storage/              SMB, FTP, SFTP, WebDAV, backup presets, gear planner, transfer manager
  Storage/MotorsportLibrary.swift  Event/session catalog, culling metadata, XMP, verified dual backup
  UI/                   Files browser, destination picker, motorsport workflow, gear planner, denoise, servers
scripts/convert_models.py   ONNX → Core ML at build time
```

### Denoising pipeline

1. `CIRAWFilter` decodes the RAW with Apple's camera pipeline, all Core Image look controls disabled, and renders tiles into a linear Rec.2020 half-float working space.
2. `TiledDenoiser` walks the image in 256×256 tiles with a 64 px overlap (the geometry RawForge uses), feeds `input` (float16, 1×3×256×256) and `cond` (`min(iso, 65535) / 6400`, float16) to the Core ML model, and stitches the results with a raised-cosine window.
3. `DNGWriter` writes an uncompressed 16-bit TIFF with `PhotometricInterpretation = 34892` (LinearRaw), `ColorMatrix1`/`ForwardMatrix1` set to the Rec.2020 → XYZ (D65) transform, `WhiteLevel = 65535`, `BlackLevel = 0`, plus make, model, ISO, orientation and capture date. The result opens in Lightroom, darktable, Capture One and LibRaw.

The large working buffers are memory mapped to temporary files, so a 48 MP export does not need to sit in RAM.

## Models

Weights come from [RawForge](https://github.com/rymuelle/RawForge) by rymuelle, MIT licensed. `scripts/convert_models.py` downloads the published ONNX exports and converts them with coremltools at build time; the `.mlpackage` files are not committed.

## Building

Requirements: Xcode 16+, XcodeGen, Python 3.11 with `coremltools`, `onnx`, `onnx2torch` and PyTorch.

```bash
pip install coremltools onnx torch torchvision onnx2torch
python scripts/convert_models.py
brew install xcodegen
xcodegen generate
open PhotoForge.xcodeproj
```

The GitHub Actions workflow builds an unsigned IPA on every push to `main`, and attaches the IPA to a GitHub release when a `v*` tag is pushed.

## Notes and limitations

- **Unsigned IPA.** The release artifact is not code signed. Install it with AltStore, Sideloadly, or sign it with your own team in Xcode. A free Apple ID requires re-signing every seven days.
- **Decoding.** Apple's RAW decoder is used instead of LibRaw, so tone controls are zeroed but the decoder still applies its own baseline exposure and demosaic. The denoiser itself runs the unmodified TreeNet weights in linear Rec.2020.
- **FTP / FTPS** supports plain FTP, Explicit FTPS (`AUTH TLS`), and Implicit FTPS. SFTP supports password and unencrypted OpenSSH Ed25519/ECDSA private-key authentication (plus on-device Ed25519 key generation) and requires explicit verification of the server host key on first connection.
- **Diagnostic logs** can be exported from Files > Troubleshooting > Export App Logs. The log omits file names and folder paths.
- **Network folders** are not mounted in the Files app; transfers happen inside PhotoForge. Background time is limited by iOS, so very large transfers should be kept in the foreground.
- **External drives.** Plug in a USB-C or Lightning drive, then add it from Files → External storage. iOS hands PhotoForge a security-scoped bookmark so the drive stays accessible across launches; if iOS revokes that access (for example after a long time away), just re-add the drive. The first time PhotoForge browses a drive, it indexes its folder listings and supported photo/RAW files. Search in the drive browser finds photos by filename or folder path; folder listings and the photo index are cached for later visits, and Refresh rebuilds the index. Copy, move, delete and import all work directly against the drive and invalidate its cached index as needed.
- **Photo view.** Open an external drive and tap the grid icon to browse its indexed photos as thumbnails. Search by file name or folder path, pull down to rebuild the index, and tap a thumbnail to open photo review.
- **Signing and external drives.** iOS only grants in-place folder access to an app whose bundle ID matches the App ID it is signed with. If a re-signing tool applies an explicit App ID without changing the bundle ID, or leaves a literal `TEAMID.*` wildcard in the signature, the Files picker stays open after **Open** and the drive is never added. PhotoForge detects this and shows a warning under External storage. Re-sign so the bundle ID and the signing App ID match, then add the drive again. File imports use copy mode, so they keep working either way.
- **LiveContainer.** LiveContainer runs PhotoForge inside its own signed process but reports PhotoForge's bundle ID to the Files picker, so the same refusal happens. In LiveContainer, open PhotoForge's settings, turn on **Fix File Picker**, leave **(Legacy) Fix File Picker** off (it forces copies, and a folder can't be copied), then relaunch PhotoForge. PhotoForge reads these settings and tells you under External storage if they need changing.
