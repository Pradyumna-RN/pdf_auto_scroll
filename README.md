# Autoscroll PDF

A distraction-free Android PDF reader with hands-free, frame-accurate auto-scrolling.

## Features

- Open any PDF from your device.
- Home screen with continue-reading, an open button and the speed control.
- Continuous page scrolling with a fixed, stable layout (no jumping while pages render).
- Start / Pause control and a speed slider.
- At the default `1.0×`, exactly one full page scrolls per minute.
  Range: `0.25×` (4 min/page) to `4.0×` (15 s/page).
- Search inside the PDF: tap the search icon, type a word or phrase, and jump
  straight to any matching page.
- Tap the page to hide the controls for clean reading; drag to pause auto-scroll
  and it resumes from where you left off.
- A side scrollbar with a draggable thumb lets you scrub straight to any page
  (the page number pops up while dragging).
- Registers as a PDF viewer, so it can be set as the default app for opening
  PDFs from any file manager, browser or download.
- Remembers your speed and the last opened PDF.

## Build

```sh
flutter pub get
flutter run
flutter build apk --release
```

The release APK is written to `build/app/outputs/flutter-apk/app-release.apk`.

## Project layout

- `lib/main.dart` – app shell and themes.
- `lib/screens/home_screen.dart` – landing screen with recent document and speed controls.
- `lib/screens/pdf_viewer_screen.dart` – reader UI, auto-scroll engine and side scrubber.
- `lib/widgets/pdf_search_sheet.dart` – in-document search UI.
- `lib/providers/pdf_viewer_provider.dart` – PDF loading, page rendering cache, speed/playback state.
- `lib/services/pdf_search_service.dart` – bridge to native PDF text extraction.
