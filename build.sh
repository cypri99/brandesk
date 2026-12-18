#!/bin/zsh
set -eu
cd "${0:A:h}"
app="${BRANDDESK_OUTPUT:-$HOME/Applications/BrandDesk.app}"
build="${BRANDDESK_BUILD:-5}"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp BrowserLauncher/clearcote_bridge.py "$app/Contents/Resources/clearcote_bridge.py"
xcrun swiftc -parse-as-library Profiles.swift BrowserLauncher/BrowserLauncher.swift Bridge.swift AutoUpdate.swift BrandDesk.swift -o "$app/Contents/MacOS/BrandDesk"
(cd MCP && go build -trimpath -o "$app/Contents/MacOS/branddesk-mcp" .)
icons=$(mktemp -d)
trap 'rm -rf "$icons"' EXIT
mkdir "$icons/AppIcon.iconset"
xcrun swift Icon.swift "$icons/AppIcon.iconset"
iconutil -c icns "$icons/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>BrandDesk</string>
<key>CFBundleIdentifier</key><string>local.branddesk.dashboard</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleName</key><string>BrandDesk</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.3.0</string>
<key>CFBundleVersion</key><string>$build</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify "$app"
