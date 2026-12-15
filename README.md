<img src="assets/icon.svg" width="88" height="88" alt="">

# OpenSCAD Viewer

OpenSCAD Viewer is a read-only 3D viewer for macOS built with SwiftUI and Metal.
Edit a model in your preferred editor and save it. The viewer refreshes in the background
and keeps the camera in place. Hold **Space** to compare the new model with the previous version.

## Get started

Use a Mac with macOS 14 or later and Metal support.

| File | What you need |
| --- | --- |
| `.stl` | The viewer opens binary and ASCII meshes directly. It treats coordinates as millimeters. |
| `.scad` | Install [OpenSCAD](https://openscad.org/downloads.html) separately. The viewer uses it to render 3D models. |

### Install with Homebrew

On Apple silicon, install the viewer from [gstark/tap](https://github.com/gstark/homebrew-tap).

```sh
brew install --cask gstark/tap/openscad-viewer
```

You can also download the app from [GitHub Releases](https://github.com/gstark/openscad-viewer/releases/latest).
Check the release notes for the signing and notarization status.

### Build from source

Use Xcode 27.2, the version tested in CI. Run these commands from the project directory.

```sh
/usr/bin/make app
/usr/bin/open "build/OpenSCAD Viewer.app"
```

## Open a model

Drop a file on the window or press **⌘O**. Use **File → Open Recent** to reopen a model.
Drag to orbit the model. Scroll or pinch to zoom at the pointer.
Press **⌘1** to return to the isometric view.

If OpenSCAD Viewer is not the default app for `.scad` files, it asks once at launch.
Choose **Make Default** to open these files in the viewer from Finder.
Choose **Not Now** to defer the question until the next launch.
Choose **Don’t Ask Again** to keep your current default and stop future prompts.
This choice leaves the default app for `.stl` files unchanged.

## Preview and Solid

SCAD files open in **Preview**. Switch to **Solid** in the toolbar to inspect the final geometry.
The viewer looks for OpenSCAD in Applications and the standard Homebrew paths.
It supports 3D models only. The tested OpenSCAD version is 2026.10.11.

**Preview** sets `$preview=true`. It shows reference parts that the design adds in this mode.
The viewer reads face colors and opacity from OpenSCAD's Object File Format (OFF) mesh export.
For example, `color("#364f6e", 0.2)` gives the housing 20% opacity.
The viewer draws more opaque parts first. It then blends the nearest back and front surfaces of each opacity layer.
Parts with the same opacity can obscure one another.

Preview requires an OpenSCAD build with color OFF export and the `lazy-union` feature.
OpenSCAD can still merge parts inside a Boolean operation.
The mesh export omits `%` background objects and `#` highlights.

**Solid** uses the final binary STL export. It shows the geometry without preview-only parts or colors.
The camera stays in place when you switch modes. Use ⌘0 to fit the new geometry.

## Customizer

In **Preview**, click **Customizer** to see the choices that the model defines.
For example, if a housing offers **View → Exploded**, select it to move the covers away
from the housing. Use **Wiring** to change which wires appear. Press ⌘0 if a part moves
outside the window.

The viewer reads string and number lists and on/off switches from the main SCAD file
above the first block of geometry or module code. It skips hidden settings, sliders,
and free-form fields. The button appears only when the file has supported choices.

Changing a choice renders the preview in the background. The viewer keeps the camera
in place and remembers valid choices across saves. **Solid** ignores these choices.
Click **Reset** to restore the file defaults. Closing the model or opening another file
clears the choices. The viewer never writes them to the SCAD file.

## Inspect geometry

| Action | Control |
| --- | --- |
| Orbit 360° horizontally or vertically | Drag in any direction. Continue past the top or bottom to turn the model upside down. |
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

## Build checks and releases

Run `/usr/bin/make check` to build, lint, and test. Tests that require Metal or OpenSCAD
run when the host provides those dependencies. The [GitHub Actions workflow](.github/workflows/ci.yml)
also checks the release archive and cask on pushes to `main` and on pull requests.

Run `/usr/bin/make package` to check the Apple silicon release build and cask locally with Homebrew.
This command uses an ad hoc signature by default and does not upload anything.

To publish, use a clean checkout of the current GitHub `main` commit on an Apple silicon Mac.
The GitHub CLI and Git must have write access to the viewer repository and the tap.
Use a Developer ID Application certificate. Set `SIGN_IDENTITY` to select a specific certificate.
Set `NOTARY_PROFILE` to a saved notarytool keychain profile to notarize the app.
Without a profile, the release is signed only. macOS can block it on first launch.

Run `/usr/bin/make homebrew` to test, sign, and publish the release.
The [release script](scripts/homebrew.sh) uploads a versioned ZIP to GitHub
and updates the checksum in `gstark/homebrew-tap`.

## License

OpenSCAD Viewer is available under the [MIT License](LICENSE).
Copyright © 2026 Gavin Stark.
