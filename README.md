<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="MacSteward icon">
</p>

<h1 align="center">MacSteward</h1>

<p align="center">Situational fan control for your Mac, plus a watch on memory, processes, ports and local services, and a Finder context menu.</p>

<p align="center">English | <a href="README.zh-CN.md">简体中文</a></p>

MacSteward controls the fans on Apple Silicon and Intel Macs: quiet in the library, early cooling under heavy load. It also keeps an eye on the things that pile up on a Mac that stays on for days, such as memory, leftover processes and forgotten dev servers, and it adds a set of file tools to Finder's context menu. You get a main window (overview, resources, ports and services, Finder menu, profiles, settings) and a menu bar panel. The UI is built with stock SwiftUI and uses Liquid Glass on macOS 26 and later; on macOS 15 it falls back to the regular materials.

The interface comes in English and Simplified Chinese and follows your system language by default. To pick one for MacSteward only, use Settings → General → Language in the app and click Reopen Now. It's the same setting as System Settings → General → Language & Region → Applications, so changing either one works.

- Requires macOS 15 or later.
- Tested on a MacBook Pro M5 (Mac17,2). Manual fan control works there, and the Max profile measured 6574 RPM.
- Intel Macs are supported according to the SMC spec and covered by unit tests, but nobody has run it on a real Intel machine yet.

## Profiles

Fan speeds are expressed as a fraction of each fan's min-to-max RPM range, so the same profile works across different Macs.

| Profile | Behavior | Good for |
| --- | --- | --- |
| System | Doesn't touch the fans | Apple's stock behavior |
| Library | Cap at 0.12 (about 2830 RPM on a 14" M5). macOS runs the fans as usual until it wants to go faster than the cap; then MacSteward takes over and holds them there | Libraries, study rooms, meetings |
| Quiet | Cap at 0.30 | Dorm rooms, offices |
| Balanced | Follows a curve above 60°C and starts cooling earlier than macOS does | Everyday use |
| Performance | Ramps up from 50°C to cut down on throttling | Rendering, compiling, games |
| Max | Full speed | Cooling down quickly |
| Smart | Switches between Library, Quiet, Balanced and Performance based on smoothed CPU load, power source and thermal pressure. It steps up after 8 s and steps down after 45 s | When you don't want to switch by hand |

Smart has a "quiet first" switch. With it on, Smart only moves between Library and Quiet, which is useful when you need to stay quiet for hours.

Why a cap instead of a custom low-speed curve? On the M5 MacBook Pro, macOS only runs the fans at around 2500 RPM with the CPU at 90°C. A hand-tuned "silent curve" can't beat that. A cap means Library and Quiet can't end up louder than the system default.

The trade-off: under sustained heavy load a cap lets the chip run hotter, so it may start throttling a little earlier than it would on System. Once thermal pressure reaches `serious` (heavy throttling is about to start) or the temperature crosses the safety limit, the cap is lifted, so you won't sit in heavy throttling for long.

### Suppress

For when the fans suddenly get loud, say you started a build in the library. Suppress drops the fans to this Mac's minimum RPM right away (they keep spinning) and hands control back after 60 seconds. That gives you time to quit whatever is hogging the CPU.

- Before it starts, the app tells you that noise will drop for 60 seconds and you should close the heavy apps now.
- If the temperature stays at 103°C (95°C on Intel), suppress ends early and returns control to macOS. The emergency full-speed rule always wins.
- Afterwards there is a cooldown of twice the time it ran, up to 120 seconds, so you can't keep the chip hot by chaining suppressions.
- It ends automatically before sleep.

```bash
steward suppress       # start
steward suppress off   # stop early
```

## Resources and ports

These are for Macs that stay on for days.

- The Resources page checks memory pressure, swap, free disk and days since the last restart. It also flags processes that keep using CPU in the background, keep growing, hold memory without a window, or were left behind after their app quit. Helper processes are grouped under their app.
- Each process group gets a category (Development, Services, Everyday, Tools, System, Other) and a purpose such as IDE, dev server, database or browser. Anything started from a terminal or an IDE counts as development. A bar above the list shows how much memory each category uses; click a category to filter.
- The Ports & Services page lists listening TCP and UDP ports with the process, PID, purpose, uptime and who can reach the port: this Mac only, one interface, or every device on the network.
- Local web services are found by sending one `GET /` to each local TCP port and reading the status, page title and server. Common dev servers (Vite, Next.js, Django, Flask, Jupyter, Ollama and others) are recognized, and the project folder they run in is shown. Ports that don't speak HTTP, such as Redis and PostgreSQL, are skipped. The probe ignores the system proxy, doesn't follow redirects and sends no cookies. You can turn it off.
- Port lookup: type a port number to see who is using it. If it's taken, you get the nearest free port.
- Dev servers that have been running for more than a day are highlighted, since they're often forgotten.

For your own processes you also get the command line and working directory, and you can end them. MacSteward checks that the PID still belongs to the same process before ending it. Processes owned by root or other users come from `netstat` and show only the name and PID.

## Finder menu

MacSteward ships a Finder Sync extension that adds items to the context menu in Finder and on the desktop. Turn on the switch on the Finder Menu page in the app. It registers and enables the extension with `pluginkit`, then waits until Finder has actually loaded it before it reports "On". If Finder doesn't pick it up, the page offers to relaunch Finder. You can also enable it in System Settings → General → Login Items & Extensions. The menu uses monochrome SF Symbols like the system menus; Open With items show the app's own icon.

What's in it:

- New File: plain text, Markdown, Word, Excel, PowerPoint, WPS, Pages, Numbers, Keynote, HTML, JSON, Python, shell scripts, PSD, AI and more. Office files are real empty documents, not renamed empty files. Pages, Numbers and Keynote documents are created by the apps themselves, so they only show up when those apps are installed. Any file can be added as a template.
- Open in Terminal, iTerm2, Ghostty, Warp, VS Code, Cursor, Zed, Xcode, Sublime Text and the JetBrains IDEs. Only installed apps appear, and you can add any other app. Terminal and iTerm2 can open a new window or a new tab.
- Copy To / Move To a list of folders, Favorites, Cut and Move Here. Name clashes get "name 2" instead of overwriting.
- Tools: file info with MD5/SHA-1/SHA-256, copy path or name, new folder with the file's name, dissolve folder, alias on desktop, AirDrop, print, set as desktop picture, pin an image to the screen, screenshot into the current folder, hide or unhide items, show or hide extensions and hidden files, lock and unlock, grant write access, fix garbled file names, Delete Immediately (asks first by default).
- Images: convert to JPEG, PNG, HEIC, WebP and ICNS, or make a Mac `.iconset` or an iOS `AppIcon.appiconset`. Output goes next to the original.
- Archives: compress to ZIP or 7z, extract zip, 7z, rar, tar, gz, bz2 and xz. Zip files are written with the UTF-8 name flag so Chinese file names survive on Windows. Extracting fixes names from Windows zips that come out garbled.
- Folder icons: tinted system folders with an embossed symbol, or your own image.
- Disk usage: sizes of everything inside a folder, with drill-down.

The default menu is short: New File, Open in App and More on the background; Open in App, More and Move To on a file. Items that only apply to certain files stay on the first level when they show up, so image conversion appears for images, Extract Here for archives and Dissolve Folder for folders. Everything can be turned on or off, renamed and reordered, and the settings page has a live preview of the menu.

Finder doesn't show extension menus in iCloud Drive, OneDrive and other file provider folders. For those, turn on the middle-click menu or the modifier + right-click menu; both act on Finder's current selection. Modifier + right-click needs Accessibility access so it can stop Finder's own menu.

How it works: the extension runs in the App Sandbox and only builds the menu. When you click an item it sends the action and the selected paths to the MacSteward app through a Mach message port, and the app does the work. The extension's entitlements allow it to look up that one port name, which other sandboxed apps can't do, so they can't send actions on its behalf. If the app isn't running, the extension launches it and retries. Settings are sent to the extension with a distributed notification and live in `~/Library/Application Support/MacSteward/FinderMenu.json`. After an update, the app reloads the extension once so Finder doesn't keep running the old one.

WebP: ImageIO can read WebP but not write it. If `cwebp` or ImageMagick is installed, MacSteward uses it for lossy WebP. Otherwise it writes lossless WebP with its own encoder; a 6016×6016 photo takes about 3 seconds and ends up smaller than the PNG.

## Safety

- Only the daemon writes to the SMC. Its local socket accepts three commands: `status`, `setProfile` and `setQuietFirst`. There is no raw SMC read/write. Each connection is checked with `getpeereid`, and only root and the user logged in at the console are allowed.
- Fan speed is always clamped to the fan's [min, max]. Writes with a mismatched type or size are rejected.
- After switching a fan to manual mode, the daemon reads the value back. If the firmware didn't take it, that's an error. If macOS takes the fan back to auto three times in a row, the Mac is treated as unsupported and MacSteward stops trying.
- Emergency full speed: at 108°C or above (99°C on Intel), or thermal pressure `critical`, fans go to max. They stay there until the temperature drops to 100°C (90°C on Intel).
- Safety limit for the quiet profiles: at 103°C or above (95°C on Intel), or thermal pressure `serious`, the cap is lifted and macOS takes over. There is 6°C of hysteresis.
- If no trustworthy temperature can be read, control goes back to macOS immediately.
- Automatic control is restored before sleep, when the daemon exits (SIGTERM/SIGINT/SIGHUP) and on uninstall. If the daemon crashes, launchd restarts it, and the first thing it does on startup is restore automatic control.
- Fanless Macs (MacBook Air) are detected as unsupported and nothing is written.

## Resource usage

- The daemon uses about 8 MB RSS and close to zero CPU. In testing, a few dozen seconds of runtime added up to 0.02–0.04 s of CPU time.
- On System there is no timer; status is read on demand. Other profiles sample every 2 seconds. Metadata for the temperature keys is cached, so each sample is a single IOKit call.
- The app only polls while the main window or the menu bar panel is visible. Once both are closed it stops waking up.

## Install

Download `MacSteward-x.y.z.dmg` from Releases, drag MacSteward into Applications and open it. On first launch it offers to install the background service, which asks for an administrator password.

The app is ad-hoc signed and not notarized by Apple. If Gatekeeper blocks it the first time, go to System Settings → Privacy & Security and click "Open Anyway".

You can also install the background service by hand:

```bash
sudo build/MacSteward.app/Contents/Resources/install.sh
```

This installs `/Library/PrivilegedHelperTools/com.macsteward.daemon`, `/Library/LaunchDaemons/com.macsteward.daemon.plist` and `/usr/local/bin/steward`. To uninstall:

```bash
sudo build/MacSteward.app/Contents/Resources/uninstall.sh
```

Closing the main window leaves MacSteward in the menu bar and hides the Dock icon. The fans are controlled by the background service, whether the app is open or not.

### Upgrading from FansCtrl

MacSteward was called FansCtrl up to version 1.4.0. The app now has a new bundle ID, and the background service has a new label, socket and config path, so the two can't talk to each other.

1. Install MacSteward and open it. It finds the old service and offers to replace it. Replacing it stops `com.fansctrl.daemon`, which hands the fans back to macOS on the way out, copies your profile settings over and removes the old helper, `/usr/local/bin/fanctl` and the old logs.
2. Your app settings, such as the interface language, are copied over on first launch. A language change takes effect after you reopen the app.
3. Delete `FansCtrl.app` from Applications. If you had turned on Open at login, turn it on again in MacSteward.

## Command line

```bash
steward status           # current state
steward set library      # system | library | quiet | balanced | performance | max | smart
steward quiet-first on   # quiet first for Smart
steward watch            # refresh every 2 seconds
steward probe            # read-only check of this Mac's fans and sensors, no daemon needed
```

To check whether your firmware accepts manual fan speeds, first run `steward set system` or uninstall the service so two processes aren't writing to the SMC at once, then:

```bash
sudo steward selftest
```

## Building from source

Requires Xcode 26 or later (the Liquid Glass APIs come from the macOS 26 SDK).

```bash
swift test
```

```bash
./scripts/build-app.sh
```

```bash
./scripts/build-dmg.sh
```

Output goes to `build/`. The icon is drawn with CoreGraphics by `scripts/make-icon.swift`. SF Symbols aren't used because their license doesn't allow them in app icons. The generated icon is committed as `Support/AppIcon.icns`; after changing the script, regenerate it with:

```bash
swift scripts/make-icon.swift build/icon && iconutil -c icns build/icon/AppIcon.iconset -o Support/AppIcon.icns
```

The DMG window background (install hint, arrow, Gatekeeper tip) is drawn by `scripts/make-dmg-background.swift` and committed as `Support/dmg-background.tiff` with 1x and 2x images. `build-dmg.sh` lays out the window through Finder, so it needs Automation access to Finder the first time. If someone has "Prefer tabs when opening documents" set to Always, Finder opens the DMG as a tab and the window size from the DMG isn't used. To regenerate the background:

```bash
swift scripts/make-dmg-background.swift Support/dmg-background.tiff
```

Signing: builds are ad-hoc signed by default. macOS records Accessibility, Full Disk Access and Automation grants against an ad-hoc app's code hash, which changes with every build, so each update looks like a new app and the grants have to be given again (the old entry stays switched on in System Settings but no longer applies; the Allow button in the app clears it first). To keep grants across updates, create a self-signed signing certificate once; `build-app.sh` picks it up automatically, or set `MACSTEWARD_SIGN_IDENTITY` to use another identity. Releases need to be signed with the same certificate every time, so back it up. It doesn't change Gatekeeper's first-launch warning, which only a paid Developer ID removes.

```bash
./scripts/make-signing-identity.sh
```

To debug without writing to the SMC or running as root (the socket path has to be shorter than 104 bytes):

```bash
.build/debug/stewardd --dry-run --socket .build/dev.sock --config .build/dev-config.json
```

```bash
MACSTEWARD_SOCKET=.build/dev.sock .build/debug/steward status
```

In dry-run status output, the "下发" column is the RPM the daemon would write, and "SMC目标" is the target the system is actually using.

### Layout

```
Sources/CSMC           AppleSMC user-space client (C, keeps the 80-byte struct layout)
Sources/FanCore        SMC encoding, model detection, profile policies, controller, Smart selector, IPC protocol,
                       process analysis and categories, port scanning, web service probe
Sources/stewardd       root daemon: control loop, socket server, sleep and signal handling
Sources/steward        command-line tool
Sources/FinderKit      Finder menu settings, menu builder and IPC messages, shared by the app and the extension
Sources/FinderTools    file tools that run in the app: templates, image conversion, WebP encoder, zip writer,
                       archives, garbled name repair, disk scan
Sources/MacStewardFinder  Finder Sync extension, packaged as MacStewardFinder.appex by build-app.sh
Sources/MacStewardApp  main window and menu bar panel (SwiftUI, Swift Charts, Liquid Glass)
Support/               Info.plist, extension plist and entitlements, app icon, install/uninstall scripts
scripts/               build the app and DMG, generate the icon
```

### Hardware notes

- Apple Silicon: mode key `F0md` (or `F0Md`). Temperature is the highest valid reading among `Tp*`/`Te*` (CPU) and `Tg*` (GPU). If an `Ftst` unlock key exists, it is set to 1 first and cleared on restore.
- Intel: newer models use `F0Md`, older ones the `FS! ` bitmask. Temperature comes from `TC0P`/`TC0D`/`TCxC`, `TG0P` and similar keys. RPM values are `fpe2` fixed point.

## Disclaimer

MacSteward talks to the SMC directly to control the fans. It has several layers of protection (RPM clamping, lifting the cap when hot, emergency full speed, handing control back on errors), but changing how your Mac cools itself is still a risk. Use it at your own judgment.

## License

[MIT](LICENSE)
