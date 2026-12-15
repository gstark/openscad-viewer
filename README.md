<img src="assets/icon.svg" width="88" height="88" alt="">

# OpenSCAD Viewer

Open a 3D model on macOS. Inspect the geometry in a native SwiftUI and Metal window.
The viewer reads files and never writes to your model.

## Build

Use macOS 14 or later with Xcode 16 or later. The build uses the macOS SDK and Swift Package Manager.

```sh
/usr/bin/make app
/usr/bin/open "build/OpenSCAD Viewer.app"
```

Run `/usr/bin/make check` to build, lint, and test. The OpenSCAD integration tests run when the app can locate OpenSCAD.

## Open a model

Drop a file on the window or press ⌘O. Use File → Open Recent to open a previous model.

- The viewer reads binary and ASCII STL files directly. It interprets coordinates as millimeters.
- For a SCAD file, the viewer runs the local OpenSCAD executable in the background. It checks Applications and the standard Homebrew paths. This build was tested with OpenSCAD 2026.10.11.
- SCAD files open in **Preview**. Switch to **Solid** in the toolbar to inspect the final geometry.
- Top-level 2D designs are unsupported.

## Preview and Solid

**Preview** sets \`$preview=true\`. It shows reference parts that the design adds in this mode.
The viewer reads face colors and opacity from OpenSCAD's OFF mesh export.
For example, \`color("#364f6e", 0.2)\` gives the housing 20% opacity.
The viewer draws more opaque parts first. It then blends the nearest back and front surfaces of each opacity layer.
Parts with the same opacity can obscure one another.

Preview requires an OpenSCAD build with color OFF export and the \`lazy-union\` feature.
OpenSCAD can still merge parts inside a Boolean operation.
The mesh export omits \`%\` background objects and \`#\` highlights.

**Solid** uses the final binary STL export. It shows the geometry without preview-only parts or colors.
The camera stays in place when you switch modes. Use ⌘0 to fit the new geometry.

## Inspect geometry

| Action | Control |
| --- | --- |
| Orbit around the model | Drag |
| Pan | Control-drag, Shift-drag, or right-drag |
| Zoom at the pointer | Scroll or pinch |
| Fit the model | Double-click or press ⌘0 |
| Isometric, front, right, top, back, left, bottom | ⌘1 through ⌘7 |
| Switch projection | ⌘P |
| Show triangle edges | ⌘E |
| Show the grid | ⌘G |
| Force a fresh render | Click Reload or press ⌘R |
| Cancel a load | ⌘. |

The lower bar shows the X, Y, and Z dimensions, triangle count, and projection.

## Reload and cache

The viewer refreshes automatically when you save the model or a dependency that OpenSCAD reports.
It waits for a short pause between saves. You can orbit, pan, and zoom while the toolbar shows progress.
**Reload** lights up when the viewer detects a change. The dot stays visible until the refresh succeeds.
The new model keeps your current camera position. If the refresh fails, the last valid model stays visible.
Save the corrected file to try again.

The first load of each SCAD mode requires OpenSCAD evaluation. The two modes use separate entries in a local mesh cache of up to 512 MiB.
The viewer checks file identity, size, and modification date for the source, dependencies, and executable.
Use ⌘R after a change to fonts or library search paths that OpenSCAD did not report.
