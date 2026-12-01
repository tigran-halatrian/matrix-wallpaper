# Matrix Wallpaper for macOS

Animated binary rain for your desktop, plus a native `Matrix.saver` screen saver.
Built with Objective-C, AppKit and CoreText. No third-party runtime dependencies.

[Русская документация](README.ru.md)

- Click-through desktop windows beneath Finder icons, across displays and Spaces.
- A `01` menu-bar control with pause, on/off and settings.
- Live preview; color, brightness, size, density, speed, trail and frame-rate controls.
- Shared wallpaper/screen-saver appearance, or an independent screen-saver profile.
- English and Russian UI: **Language → System default / English / Русский**.
- Battery options, automatic pauses when hidden/asleep/locked, optional login startup.

## Screenshots

Live wallpaper:

![Green binary rain on the desktop](docs/screenshots/wallpaper.png)

Native settings with live preview and English/Russian language selection:

![Matrix settings window in English](docs/screenshots/settings.png)

## Download and install (no build required)

Download **MatrixWallpaper-2.1.1-macOS-universal.zip** from the
[latest release](https://github.com/tigran-halatrian/matrix-wallpaper/releases/latest).
It includes a universal app for Apple silicon and Intel Macs running macOS 12+.

1. Unzip the download and open **MatrixWallpaper.app** from the extracted folder.
2. Click **Install**. The app installs itself, its screen saver and its login agent for your user account.
3. Use the **01** menu for settings. Select **Matrix** in macOS Screen Saver settings.

No Python, Xcode, Terminal commands or administrator access are needed for this download.
The build is **ad-hoc signed, not notarized**. After an initial blocked launch, macOS may
require **System Settings → Privacy & Security → Open Anyway**; the screen saver may
need the same approval. See [Apple's instructions](https://support.apple.com/102445).
The installer preserves macOS security settings and existing app preferences.
`SHA256SUMS` on the release page lets you verify the download.

## Install from source

Requires macOS 12 or later, Python 3, and Xcode Command Line Tools (`xcode-select --install`).
The build uses the installed Apple SDK. Apple silicon and Intel builds are supported;
the current runtime has been checked on Apple silicon. Older macOS versions are deployment
targets, not an exhaustive compatibility test matrix.

```sh
git clone https://github.com/tigran-halatrian/matrix-wallpaper.git
cd matrix-wallpaper
python3 build_install.py
```

This builds, tests, ad-hoc signs and installs:

- `~/Applications/MatrixWallpaper.app`
- `~/Library/Screen Savers/Matrix.saver`
- `~/Library/LaunchAgents/local.matrixwallpaper.plist`

The wallpaper starts immediately. Use **01 → Settings…**, or reopen the app, to configure it.
Existing preferences are retained; replaced installations are backed up under
`~/Library/Application Support/MatrixWallpaper/Backups/`. Installation rolls back if activation fails.

To use the screen saver, choose **Matrix** in macOS Screen Saver settings. On newer macOS
versions this is under **Wallpaper → Screen Saver → Custom → Other**. The app opens the
Wallpaper settings pane; selecting a screen saver remains a system-settings choice.
The screen saver runs in the user session; it does not replace the password-entry interface
or the pre-login/FileVault screen. The installed app requires no Accessibility or screen-recording permission.

## Build and verify

```sh
python3 build_install.py --check --sanitize  # isolated checks; no installation/preferences changes
python3 build_install.py --build-only       # save signed bundles under build/
python3 build_install.py --build-only --universal  # arm64 + x86_64 bundles
```

Checks cover preference validation, persistence and synchronization, localization, rendering,
display changes, window ownership, pause/resume, and loading the screen-saver bundle.
Some AppKit checks require an available macOS GUI session.

To reproduce the release ZIP, including native installer/upgrade/rollback checks:

```sh
python3 package_release.py
```

Ad-hoc signatures are for local builds. Public downloaded binaries need Developer ID signing
and notarization for normal Gatekeeper trust; current downloads are not notarized.

## Remove

For the prebuilt download: select another screen saver, choose **01 → Quit**, then move
`~/Applications/MatrixWallpaper.app`, `~/Library/Screen Savers/Matrix.saver` and
`~/Library/LaunchAgents/local.matrixwallpaper.plist` to the Trash. Preferences are retained.

For a source installation, select another screen saver first, then run:

```sh
python3 build_install.py --uninstall
```

This stops the agent and removes the app, saver and LaunchAgent. Preferences and a backup
are retained. **Quit** in the menu stops the current session; **Launch at login** controls the next login.

## Implementation

`MatrixCore` contains the simulation, batched glyph renderer and validated preferences.
`MatrixSettings` and `Resources/*.lproj` provide the shared native UI.
`MatrixWallpaper.m` manages desktop windows, the menu and power/session events;
`MatrixScreenSaver.m` adapts the renderer to `ScreenSaverView`.
`MatrixInstaller` provides the native per-user installer with backups and rollback.

Preferences live in `~/Library/Application Support/MatrixWallpaper/Settings.plist`.
The sandboxed screen-saver host keeps a local cache; small validated snapshots synchronize
processes through distributed notifications. The app makes no network requests and contains no analytics.

## License

[MIT](LICENSE). You may use, modify and redistribute the code under those terms.
