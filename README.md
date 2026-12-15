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

If OpenSCAD Viewer is not the default app for `.scad` files, it asks once at launch.
Choose **Make Default** to open these files in the viewer from Finder.
Choose **Not Now** to defer the question until the next launch.
Choose **Don’t Ask Again** to keep your current default and stop future prompts.
This choice leaves the default app for `.stl` files unchanged.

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
| Orbit 360° horizontally or vertically | Drag past the top or bottom to turn the model upside down |
| Pan | Control-drag, Shift-drag, or right-drag |
| Zoom at the pointer | Scroll or pinch |
| Fit the model | Double-click or press ⌘0 |
| Isometric, front, right, top, back, left, bottom | ⌘1 through ⌘7 |
| Switch projection | ⇧⌘P |
| Show or close a section cut | ⌘K |
| Hide the most transparent layer temporarily | Hold H |
| Compare with the previous render or a pinned reference | Hold Space |
| Print the visible model | ⌘P |
| Show triangle edges | ⌘E |
| Show the grid | ⌘G |
| Force a fresh render | Click Reload or press ⌘R |
| Cancel a load | ⌘. |

The lower bar shows the X, Y, and Z dimensions, triangle count, and projection.

## Sections and layers

Click **Section** to cut through the model. Select X, Y, or Z.
Move the slider or enter a position in millimeters. Click the arrows to show the other side.
The plane stays at the same coordinate across reloads. The cut reveals the inside of the mesh.
It does not add solid faces at the cut.

Open **Layers** in a Preview with transparent geometry. Use the eye buttons to hide or show a group.
Use the sliders to change opacity. Reset restores the original appearance.
OpenSCAD supplies face colors and opacity. Parts with the same original opacity share a control.
The section and layer controls update the view without running OpenSCAD.

## Compare renders

After a successful refresh, hold Space to see the previous render from the same camera position.
Release Space to return. Use **Compare → Show Previous Render** to keep it on screen.
The lower bar identifies the previous render or reference.

Select **Compare → Pin as Reference** to keep the visible render across multiple saves.
Only one reference stays in memory. Failed refreshes leave it intact.
Comparisons use the same file and rendering mode. A pinned reference becomes available again
when you return to its mode. Opening a different file clears the reference.

## Print

Choose **File → Print** to print the visible view or save a PDF.
The viewer renders the current camera, section, layer visibility, colors, and edges on white.
The page omits the grid, compass, and controls. The viewer trims empty space and centers the
visible geometry on a single page. The print fits the paper and is not a scale drawing.

## Reload and cache

The viewer refreshes automatically when you save the model or a dependency that OpenSCAD reports.
It waits for a short pause between saves. You can orbit, pan, and zoom while the toolbar shows progress.
**Reload** lights up when the viewer detects a change. The dot stays visible until the refresh succeeds.
The new model keeps your current camera position. If the refresh fails, the last valid model stays visible.
Save the corrected file to try again.

The first load of each SCAD mode requires OpenSCAD evaluation. The two modes use separate entries in a local mesh cache of up to 512 MiB.
The viewer checks file identity, size, and modification date for the source, dependencies, and executable.
Use ⌘R after a change to fonts or library search paths that OpenSCAD did not report.
