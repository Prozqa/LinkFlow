#!/bin/zsh
# Local development build. Never installs, opens a URL, or changes login items.
set -euo pipefail
cd "${0:A:h:h}"
app=".build/LinkFlow.app"
icons=".build/LinkFlow.iconset"
target="$(/usr/bin/uname -m)-apple-macos14.4"
/usr/bin/plutil -lint Resources/Info.plist Resources/Entitlements.plist
/bin/mkdir -p "$icons" "$app/Contents/MacOS" "$app/Contents/Resources"
/usr/bin/xcrun swiftc -swift-version 5 -warnings-as-errors scripts/Icon.swift -o .build/render-icon
.build/render-icon "$icons"
/usr/bin/iconutil -c icns -o "$app/Contents/Resources/LinkFlow.icns" "$icons"
/usr/bin/xcrun swiftc -swift-version 5 -parse-as-library -target "$target" \
    -warnings-as-errors -O Sources/*.swift -o .build/LinkFlow
/bin/cp -X Resources/Info.plist "$app/Contents/"
/bin/cp -X .build/LinkFlow "$app/Contents/MacOS/"
/usr/bin/codesign --force --sign - --timestamp=none --options runtime \
    --entitlements Resources/Entitlements.plist "$app"
/bin/echo "Built $app ($target)"
