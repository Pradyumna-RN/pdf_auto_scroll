# Autoscroll

A distraction-free Android PDF reader with hands-free, frame-accurate auto-scrolling.

## Features

- Open any PDF from your device.
- Home screen with continue-reading, an open button and the speed control.
- Continuous page scrolling with a fixed, stable layout (no jumping while pages render).
- Start / Pause control and a speed slider.
- At the default `1.0×`, exactly one full page scrolls per minute.
  Range: `0.25×` (4 min/page) to `4.0×` (15 s/page).
- Search inside the PDF, Drive-style: tap the search icon to open a floating
  find bar at the top of the reader, and every match is highlighted in yellow
  with the active match in amber. Navigate matches with the up/down arrows or
  Enter; "3 / 12" shows the current position, and Enter moves to the next match.
- Tap the page to hide the controls for clean reading; drag to pause auto-scroll
  and it resumes from where you left off.
- A side scrollbar with a draggable thumb lets you scrub straight to any page
  (the page number pops up while dragging).
- Registers as a PDF viewer, so it can be set as the default app for opening
  PDFs from any file manager, browser or download.
- Remembers your speed and the last opened PDF.
- Material 3 Expressive design: superellipse surfaces, heavy tight typography,
  palette-tinted soft shadows and tonal gradients instead of flat panels.
- Three-color palette (Surface / Panels / Accent) is live-editable: double-tap
  the home logo to open the hidden menu with a color wheel, presets and hex
  fields. Everything, including the status bar, follows the Panels color.

## Build

```sh
flutter pub get
flutter run
flutter build apk --release
```

The release APK is written to `build/app/outputs/flutter-apk/app-release.apk`.

## Project layout

- `lib/main.dart` – app shell, Material 3 Expressive theme and palette roles.
- `lib/theme/expressive.dart` – shared shape, shadow and motion tokens.
- `lib/theme/palette.dart` – the three user colors and derived tints.
- `lib/screens/home_screen.dart` – landing screen with recent document and speed controls.
- `lib/screens/pdf_viewer_screen.dart` – reader UI, auto-scroll engine, side scrubber, Google Drive-style find bar and match highlighting.
- `lib/providers/pdf_viewer_provider.dart` – PDF loading, page rendering cache, speed/playback state.
- `lib/services/pdf_search_service.dart` – bridge to native PDF text extraction; returns normalized match rectangles for highlighting.
- `android/app/src/main/kotlin/com/prady/autoscroll/PdfFindSession.kt` – PDFBox text-position walk and match rect extraction.
