<p align="center">
  <img src="fastlane/metadata/android/en-US/images/icon.png" alt="Envanter icon" width="112">
</p>

<h1 align="center">Envanter</h1>

<p align="center">
  A local-first, visual inventory app for home, workshop, storage, or library.<br>
  Runs on Android and Linux desktop · English and Turkish
</p>

<p align="center">
  <a href="README.md">Türkçe</a> · <strong>English</strong>
</p>

<p align="center">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/2.png" width="30%"
       alt="Inside a folder: stacked folder cards in deck view">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/1.png" width="30%"
       alt="Home screen: book covers in grid view">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/3.png" width="30%"
       alt="Side menu: panels, pages, and total record count">
</p>

<p align="center"><sub>From left to right: inside a folder in deck view, a library in grid view (Turkish UI),
and the side menu.</sub></p>

## Features

Everything lives in a single tree of folders and items. No server or account is required —
data stays on your device and can optionally sync over local Wi-Fi.

- **Views & organization:** Deck, list, and grid views; unlimited folder nesting;
  light/dark themes and tablet/landscape layouts; drag-and-drop moving, bulk selection,
  favorites, a **Drawer** for unplaced items, and **Lost** tracking.
- **Fast entry & attachments:** Photos, icons, colors, notes, batch **Add a series**
  (continuous camera capture or multi-photo import), one-tap **Duplicate**, and file
  attachments (PDFs, photos, videos, links).
- **Search, QR & barcodes:** Diacritic-insensitive search, filters, and on-device
  **Search by photo**; open-source **zxing-cpp** QR and product barcode scanning, printable
  A4 QR label sheets, box contents export (PDF / CSV), and an **Audit / count** wizard.
- **Stock, dates & tracking:** Quantities and units, multi-expiry lots (FEFO), shelf life,
  warranty tracking, and reminders; **Shopping list** (with home-screen widget),
  **Maintenance** cycles and history, **Lent & Borrowed** tracking with return-day reminders,
  and **Value** reports (PDF).
- **Multiple inventories & backups:** Separate inventories (Home, Workshop, Library…),
  cross-inventory search and transfer, open `.zip` export/import (merge-based), weekly
  automatic backups, and a 30-day trash.
- **Local network sharing:** Serverless sync over the same Wi-Fi (between Android and Linux)
  with field-level merging, approval review, roles, who last changed a record, and **Only on
  this device** private records.

## Installation

APK and AppImage files are on the repository's **Releases** page; verify them with `SHA256SUMS.txt`.

### Android

- A single file (`Envanter-<version>.apk`) for every phone and tablet.
- Android 7.0 or higher (`minSdk 24`).
- No Google Play Services or proprietary libraries required.

### Linux (AppImage)

Runs directly on x86_64 Linux distributions (glibc 2.34 or newer: Ubuntu 22.04, Debian 12, Fedora 35
and later) as a single AppImage file:

```bash
chmod +x Envanter-*-x86_64.AppImage
./Envanter-*-x86_64.AppImage
```

To integrate into your application menu with its icon (no root required):

- From the app: **Settings → Mine → Desktop → Install to application menu**
- From a terminal: `./Envanter-*-x86_64.AppImage --install` (`--uninstall` to remove)
- Or with **Gear Lever** / **AppImageLauncher**

Data is stored under `~/.local/share/com.envanter.envanter/` (uninstalling leaves your data
untouched). Live camera scanning and GPS location are Android-only; local network sync works
directly between Android and Linux devices.

To sync with your phone, join the phone's inventory from the computer (**Sharing → Scan the
network**). The computer always starts the connection, so no firewall settings are needed. The
desktop app syncs while it is open (even minimized); unlike the phone, it does not sync in the
background. Optional: allowing port 47810 (e.g. `sudo ufw allow 47810`) makes changes from the
phone arrive on the computer right away.

## Building from source

With the Flutter SDK installed:

```bash
flutter pub get
flutter test
flutter build apk --release          # Android APK (unsigned without android/key.properties)
flutter build linux --release        # Linux desktop
./tool/build_appimage.sh             # Linux AppImage
./tool/build_release.sh              # Release files (dist/release-<version>/)
```

## License

Copyright © 2026 Murat Boy

Envanter is free software: you can redistribute it and/or modify it under the terms of
the GNU General Public License, version 3 (GPL-3.0), as published by the Free Software
Foundation. It is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A
PARTICULAR PURPOSE. See [LICENSE](LICENSE) for the full text.

The bundled Manrope and Fraunces fonts are distributed under their own license, the
SIL Open Font License 1.1 (`assets/fonts/*-OFL.txt`).

## Development note

Envanter was developed with the help of AI coding tools. Most of the code, tests, documentation,
and packaging scripts were written with AI assistance; design decisions, review, and device
testing are my own.
