APP = build/OpenSCAD Viewer.app
CONTENTS = $(APP)/Contents

.PHONY: app check
app:
	/usr/bin/xcrun --sdk macosx swift build -Xswiftc -O
	/bin/mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	/bin/cp .build/debug/Viewer "$(CONTENTS)/MacOS/"
	/bin/cp Info.plist "$(CONTENTS)/"
	/bin/cp assets/Viewer.icns "$(CONTENTS)/Resources/"
	/usr/bin/codesign --force --sign - "$(APP)"

check:
	/usr/bin/xcrun --sdk macosx swift build
	/usr/bin/xcrun swift-format lint --strict -r Package.swift Sources Tests
	/usr/bin/xcrun --sdk macosx swift test
