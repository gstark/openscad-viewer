APP = build/OpenSCAD Viewer.app
CONTENTS = $(APP)/Contents
CONFIG = debug

.PHONY: app check package homebrew
app:
	/usr/bin/xcrun --sdk macosx swift build -c $(CONFIG) -Xswiftc -O
	/bin/mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	/bin/cp .build/$(CONFIG)/Viewer "$(CONTENTS)/MacOS/"
	/bin/cp Info.plist "$(CONTENTS)/"
	/bin/cp assets/Viewer.icns "$(CONTENTS)/Resources/"
	/bin/cp LICENSE "$(CONTENTS)/Resources/"
	/usr/bin/codesign --force --sign - "$(APP)"

check:
	/usr/bin/xcrun --sdk macosx swift build
	/usr/bin/xcrun swift-format lint --strict -r Package.swift Sources Tests
	/usr/bin/xcrun --sdk macosx swift test

package:
	/bin/bash scripts/homebrew.sh

homebrew: check
	/bin/bash scripts/homebrew.sh --publish
