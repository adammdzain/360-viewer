# 360 Viewer

Double-click any image in Finder:

- **360° photo** → opens in an interactive sphere viewer.
- **anything else** → goes straight to the app that opened it before (Preview), ~0.3 s.

A photo counts as 360° if it carries the GPano `ProjectionType=equirectangular` tag (DronePano exports,
DJI, Insta360, Ricoh, GoPro…), or, with no tag, if it is exactly 2:1 and at least 2000 px wide.

**DNG panoramas** (DronePano's DNG export): right-click → *Open With* → **360 Viewer**, or *View in 360*. 360 Viewer is
deliberately not made the default for DNG, so double-clicking drone frames still opens your usual raw app.

**Backup:** right-click any image → *Quick Actions* → **View in 360** forces it into the viewer.
(If it's missing: System Settings → Keyboard → Keyboard Shortcuts → Services → Files and Folders → tick *View in 360*.)

## Download

**Mac app (Apple Silicon: M1 or newer, macOS 13+):**
[**360-Viewer.zip** from the latest release](https://github.com/adammdzain/360-viewer/releases/latest).
Unzip, then:

1. Drag **360 Viewer.app** into **Applications**.
2. Optional: double-click **View in 360.workflow** to install the right-click Quick Action.
3. Optional: make it the default for JPEG / TIFF / PNG / HEIC (non-360 photos still go straight to Preview):
   `"/Applications/360 Viewer.app/Contents/MacOS/Pano360" --make-default` — undo with `--restore-defaults`.

The app is free and not signed with a paid Apple developer certificate, so the first time macOS says it
*"cannot be opened"*. Click **Done**, open **System Settings → Privacy & Security**, and click **Open Anyway**
next to *"360 Viewer was blocked…"*. (Or: `xattr -dr com.apple.quarantine "/Applications/360 Viewer.app"`.)

Made to view panoramas from [DronePano](https://github.com/adammdzain/dronepano), but it opens any
360° photo.

## Controls

| | |
|---|---|
| Drag / two-finger swipe / arrow keys | look around |
| Scroll wheel, pinch, ⌘-swipe, `+` `-` | zoom |
| `F` or double-click | full screen |
| `Space` | auto-rotate |
| `R` | reset view |
| `P` | open this file in Preview |

Shows a quick 2048 px version at once, then the sharp version (up to 16384 px wide; 16-bit TIFFs supported).

## Build from source / undo

```
./build.sh             # build, install to ~/Applications, install the Quick Action
./build.sh --default   # ...and make it the default for JPEG / TIFF / PNG / HEIC
```

Undo: open **360 Viewer** → menu *360 Viewer → Restore Previous Default Apps*, or

```
~/Applications/360\ Viewer.app/Contents/MacOS/Pano360 --restore-defaults
```

Other commands: `--status`, `--check FILE…` (would it open as 360?), `--view FILE…`, `--render IN OUT.png [yaw pitch fov]`.

Files: `Sources/main.swift` (whole app), `Info.plist`, `make_icon.swift`, `QuickAction/View in 360.workflow`, `build.sh`.

## License

MIT — see `LICENSE`.
