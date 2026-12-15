#!/bin/bash
set -euo pipefail

repo=gstark/openscad-viewer
tap=gstark/homebrew-tap
publish=false
if [[ ${1:-} == --publish ]]; then
  publish=true
  gh="$(command -v gh)"
  revision="$(/usr/bin/git rev-parse HEAD)"
  if [[ -n "$(/usr/bin/git status --porcelain)" ||
        "$revision" != "$("$gh" api "repos/$repo/commits/main" --jq .sha)" ]]; then
    echo "Publish from a clean checkout of the current GitHub main commit." >&2
    exit 1
  fi
fi

base="$(/usr/bin/plutil -extract CFBundleShortVersionString raw Info.plist)"
stamp="$(/bin/date -u +%Y%m%d%H%M)"
version="$base-$stamp"
out="build/release-$version"
app="$out/OpenSCAD Viewer.app"
zip="$out/OpenSCAD-Viewer-$version-arm64.zip"
cask="$out/openscad-viewer.rb"
/bin/mkdir -p "$out"
/usr/bin/make app CONFIG=release APP="$app"
/usr/bin/lipo -verify_arch arm64 "$app/Contents/MacOS/Viewer"
/usr/bin/plutil -replace CFBundleVersion -string "$stamp" "$app/Contents/Info.plist"

if $publish || [[ -n ${SIGN_IDENTITY:-} ]]; then
  /usr/bin/codesign --force --options runtime --timestamp \
    --sign "${SIGN_IDENTITY:-Developer ID Application}" "$app"
else
  /usr/bin/codesign --force --sign - "$app"
fi
/usr/bin/codesign --verify --strict "$app"
archive() {
  /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
}
archive
if $publish && [[ -n ${NOTARY_PROFILE:-} ]]; then
  /usr/bin/xcrun notarytool submit "$zip" --keychain-profile "$NOTARY_PROFILE" --wait
  /usr/bin/xcrun stapler staple "$app"
  /usr/bin/xcrun stapler validate "$app"
  archive
fi
/usr/bin/unzip -tq "$zip"
sha="$(/usr/bin/shasum -a 256 "$zip" | /usr/bin/cut -d' ' -f1)"
identifier="$(/usr/bin/plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")"
/bin/cat > "$cask" <<EOF
cask "openscad-viewer" do
  version "$version"
  sha256 "$sha"

  url "https://github.com/$repo/releases/download/v#{version}/OpenSCAD-Viewer-#{version}-arm64.zip"
  name "OpenSCAD Viewer"
  desc "Native viewer for OpenSCAD models and STL meshes"
  homepage "https://github.com/$repo"

  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "OpenSCAD Viewer.app"

  uninstall quit: "$identifier"

  caveats <<~EOS
    Install OpenSCAD separately to view .scad files. STL files open directly.
  EOS
end
EOF
brew="$(command -v brew)"
"$brew" ruby -e '
  require "cask/cask_loader"
  require "digest"
  path, zip = ARGV
  cask = Cask::CaskLoader.from_content(File.read(path))
  abort "Cask URL mismatch" unless File.basename(cask.url.to_s) == File.basename(zip)
  abort "Cask checksum mismatch" unless cask.sha256.to_s == Digest::SHA256.file(zip).hexdigest
' -- "$cask" "$zip"
if ! $publish; then
  echo "Prepared $zip and $cask"
  exit 0
fi

checkout="$(/usr/bin/mktemp -d)"
trap '/bin/rm -rf "$checkout"' EXIT
/usr/bin/git clone --depth 1 "https://github.com/$tap.git" "$checkout"
/bin/cp "$cask" "$checkout/Casks/"
/usr/bin/git -C "$checkout" add Casks/openscad-viewer.rb
/usr/bin/git -C "$checkout" commit -m "openscad-viewer $version"
notes="Apple silicon, macOS 14 or later. Install OpenSCAD separately for .scad files."
if [[ -z ${NOTARY_PROFILE:-} ]]; then
  notes="$notes This build is Developer ID signed but not notarized."
fi
"$gh" release create "v$version" "$zip" --repo "$repo" --target "$revision" \
  --title "OpenSCAD Viewer $version" --notes "$notes"
/usr/bin/git -C "$checkout" push origin HEAD:main
