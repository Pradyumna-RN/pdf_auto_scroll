# Autoscroll

A distraction-free Android PDF reader with hands-free, frame-accurate auto-scrolling.

## Download

Grab the signed release APK from the [latest release](https://github.com/Pradyumna-RN/pdf_auto_scroll/releases/latest):

**<https://github.com/Pradyumna-RN/pdf_auto_scroll/releases/download/v1.0.0/app-release.apk>**

Android will ask you to allow installing from an unknown source the first time.
Autoscroll registers as a PDF viewer, so you can also set it as the default app
for opening PDFs from any file manager, browser or download.

## Features

- Open any PDF from your device.
- Home screen with continue-reading, an open button and the speed control.
- Continuous page scrolling with a fixed, stable layout (no jumping while pages render).
- Start / Pause control and a speed slider.
- At the default `1.0×`, exactly one full page scrolls per minute.
  Range: `0.25×` (4 min/page) to `4.0×` (15 s/page).
- Fast-forward button: hold it to boost playback to `4×` by default for as
  long as you keep your finger down, releasing to return to your reading speed.
  While holding, swipe up to speed up or swipe back down to slow down, one
  `1×` step per notch from `1×` to `20×`. Tap to latch fast-forward on or off,
  and double-tap to pick any boost from `1×` to `20×`; the chosen speed is
  remembered. If fast-forward is turned off while left at `1×`, it snaps back
  to the `4×` default so the next tap boosts instead of looking stuck.
- Search inside the PDF, Drive-style: tap the search icon to open a floating
  find bar at the top of the reader, and every match is highlighted in yellow
  with the active match in amber. Navigate matches with the up/down arrows or
  Enter; "3 / 12" shows the current position, and Enter moves to the next match.
- Tap the page to hide the controls for clean reading; drag to pause auto-scroll
  and it resumes from where you left off.
- A side scrollbar with a draggable thumb lets you scrub straight to any page
  (the page number pops up while dragging).
- Pinch to zoom from `1×` to `5×`, anchored on your fingers, with no snap-back
  when you let go.
- Remembers your speed, the last opened PDF, and the exact scroll position of
  each document, so reopening a file drops you back where you stopped.
- Keeps the screen awake while auto-scrolling.
- Haptic feedback on every button and slider: light ticks on choices, a soft
  confirm on buttons, a firm thump on play/pause.
- Material 3 Expressive design: superellipse surfaces, heavy tight typography,
  palette-tinted soft shadows and tonal gradients instead of flat panels.
- Three-color palette (Surface / Panels / Accent) is live-editable: double-tap
  the home logo to open the hidden menu with a color wheel, presets and hex
  fields. Everything, including the status bar, follows the Panels color.
- Checks GitHub Releases for updates: when a newer release is published, the
  home screen shows an "Update available" card that downloads the new APK and
  hands it to Android's installer. You can also check manually from the
  Customize colors menu.

## Publishing an update

1. Bump `version: X.Y.Z+N` in `pubspec.yaml` and build:
   `flutter build apk --release`.
2. Commit and push, then publish a GitHub release tagged `vX.Y.Z` with
   `app-release.apk` attached to it.
3. Apps on older versions will see the update card on their next launch and
   can install it in one tap.

## Requirements

- Android 6.0 (API 23) or newer.
- Flutter 3.44+ and the Android SDK to build from source.

## Build

```sh
flutter pub get
flutter run                      # debug on a connected device
flutter build apk --release      # universal signed release APK
```

The release APK is written to `build/app/outputs/flutter-apk/app-release.apk`.

Release builds are signed from `android/key.properties` plus the keystore it
points at. Both are git-ignored and must be supplied locally; without them the
build falls back to debug signing.

## Project layout

- `lib/main.dart` — app shell, Material 3 Expressive theme and palette roles.
- `lib/theme/expressive.dart` — shared shape, shadow and motion tokens.
- `lib/theme/palette.dart` — the three user colors and derived tints.
- `lib/screens/home_screen.dart` — landing screen with recent document and speed controls.
- `lib/screens/pdf_viewer_screen.dart` — reader UI, auto-scroll engine, pinch zoom, side scrubber, Drive-style find bar and match highlighting.
- `lib/providers/pdf_viewer_provider.dart` — PDF loading, page rendering cache, speed, playback and resume state.
- `lib/services/pdf_search_service.dart` — bridge to native PDF text extraction; returns normalized match rectangles for highlighting.
- `lib/services/haptics.dart` — the single tactile vocabulary used across the app.
- `android/app/src/main/kotlin/com/prady/autoscroll/PdfFindSession.kt` — PDFBox text-position walk and match rect extraction.

## Known limitations

- Search only finds text in real text PDFs. Scanned, image-only documents have
  no text layer, so they return no matches (OCR is not included).
- Very large PDFs (hundreds of megabytes) may take a moment to open on low-end
  devices.
