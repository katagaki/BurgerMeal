#!/bin/zsh
set -e
cd "$(dirname "$0")/.."
SCRATCH="${SCRATCH:-/tmp/MealViewerBuild}"
swift build -c release --scratch-path "$SCRATCH"
"$SCRATCH/release/mealgen" Models
APP="Build/Meal Viewer.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$SCRATCH/release/MealViewer" "$APP/Contents/MacOS/MealViewer"
cp "$SCRATCH/release/mealrender" "$APP/Contents/MacOS/mealrender"
cp Models/Meal.usdz Models/Diner.usdz Models/Meal.parts.json Models/Meal.ao Models/Diner.ao "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Meal Viewer</string>
    <key>CFBundleDisplayName</key><string>Meal Viewer</string>
    <key>CFBundleIdentifier</key><string>com.tsubuzaki.MealViewer</string>
    <key>CFBundleExecutable</key><string>MealViewer</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.graphics-design</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $APP"
