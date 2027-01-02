#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APP_NAME="Refine Reed"
BUNDLE_ID="com.refinereed.app"
VERSION="${REED_VERSION:-1.0.0}"
BUILD_NUMBER="${REED_BUILD:-1}"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
CONFIG="release"
SKIP_BUILD=false

while [ "$#" -gt 0 ]; do
    case "$1" in
        --config)
            if [ "$#" -lt 2 ]; then
                echo "[package] --config requires debug or release" >&2
                exit 2
            fi
            CONFIG="$2"
            shift 2
            ;;
        --skip-build)
            SKIP_BUILD=true
            shift
            ;;
        *)
            echo "[package] unknown argument: $1" >&2
            echo "usage: scripts/package.sh [--config debug|release] [--skip-build]" >&2
            exit 2
            ;;
    esac
done

case "$CONFIG" in
    debug|release) ;;
    *)
        echo "[package] invalid config '$CONFIG': expected debug or release" >&2
        exit 2
        ;;
esac

DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"
BIN="$ROOT/.build/$CONFIG/RefineReed"
ICON_NAME="AppIcon"
PREBUILT_ICON="$ROOT/assets/AppIcon.icns"
SOURCE_ICON="$ROOT/assets/icon.svg"

validate_dotted_numeric() {
    local name="$1"
    local value="$2"
    if [[ ! "$value" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
        echo "[package] invalid $name '$value': expected numeric dotted value matching ^[0-9]+(\.[0-9]+)*$" >&2
        exit 1
    fi
}

validate_dotted_numeric REED_VERSION "$VERSION"
validate_dotted_numeric REED_BUILD "$BUILD_NUMBER"

if [ "$SKIP_BUILD" = true ]; then
    echo "[package] reusing prebuilt RefineReed $CONFIG binary at $BIN"
else
    echo "[package] building RefineReed $CONFIG binary (arm64)"
    swift build -c "$CONFIG" --product RefineReed --arch arm64
fi

if [ ! -x "$BIN" ]; then
    echo "[package] missing $CONFIG binary at $BIN" >&2
    exit 1
fi

LIPO_INFO="$(/usr/bin/lipo -info "$BIN")"
echo "[package] $LIPO_INFO"
if ! printf '%s\n' "$LIPO_INFO" | grep -qE 'is architecture: arm64$'; then
    echo "[package] expected a thin arm64 binary at $BIN, got: $LIPO_INFO" >&2
    exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/RefineReed"
chmod +x "$APP/Contents/MacOS/RefineReed"
printf 'APPL????' > "$APP/Contents/PkgInfo"

ICON_TMP="$(mktemp -d)"
trap 'rm -rf "$ICON_TMP"' EXIT

validate_icns() {
    local candidate="$1"
    [ -s "$candidate" ] || return 1
    rm -rf "$ICON_TMP/validate.iconset"
    /usr/bin/iconutil -c iconset "$candidate" -o "$ICON_TMP/validate.iconset" >/dev/null 2>&1
}

build_icns_from_svg() {
    local output="$1"
    local base="$ICON_TMP/base.png"
    if command -v rsvg-convert >/dev/null 2>&1; then
        rsvg-convert -w 1024 -h 1024 -o "$base" "$SOURCE_ICON" || return 1
    elif command -v qlmanage >/dev/null 2>&1; then
        mkdir -p "$ICON_TMP/ql"
        qlmanage -t -s 1024 -o "$ICON_TMP/ql" "$SOURCE_ICON" >/dev/null 2>&1 || return 1
        base="$ICON_TMP/ql/icon.svg.png"
        if [ ! -s "$base" ]; then
            base="$(find "$ICON_TMP/ql" -maxdepth 1 -type f -name '*.png' | head -n 1)"
        fi
    else
        return 1
    fi
    [ -s "$base" ] || return 1
    local iconset="$ICON_TMP/AppIcon.iconset"
    rm -rf "$iconset"
    mkdir -p "$iconset"
    local entry size name
    for entry in \
        "16 icon_16x16.png" \
        "32 icon_16x16@2x.png" \
        "32 icon_32x32.png" \
        "64 icon_32x32@2x.png" \
        "128 icon_128x128.png" \
        "256 icon_128x128@2x.png" \
        "256 icon_256x256.png" \
        "512 icon_256x256@2x.png" \
        "512 icon_512x512.png" \
        "1024 icon_512x512@2x.png"; do
        size="${entry%% *}"
        name="${entry#* }"
        /usr/bin/sips -z "$size" "$size" "$base" --out "$iconset/$name" >/dev/null 2>&1 || return 1
    done
    /usr/bin/iconutil -c icns "$iconset" -o "$output" >/dev/null 2>&1 || return 1
    validate_icns "$output"
}

ICON_BUNDLED=false
if validate_icns "$PREBUILT_ICON"; then
    cp "$PREBUILT_ICON" "$APP/Contents/Resources/$ICON_NAME.icns"
    ICON_BUNDLED=true
    echo "[package] using prebuilt assets/AppIcon.icns"
elif [ -f "$SOURCE_ICON" ] && build_icns_from_svg "$ICON_TMP/generated.icns"; then
    cp "$ICON_TMP/generated.icns" "$APP/Contents/Resources/$ICON_NAME.icns"
    ICON_BUNDLED=true
    echo "[package] generated AppIcon.icns from assets/icon.svg"
else
    echo "[package] warning: no valid AppIcon.icns available; packaging without a bundle icon" >&2
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>RefineReed</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

if [ "$ICON_BUNDLED" = true ]; then
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string $ICON_NAME" "$APP/Contents/Info.plist" >/dev/null
fi

/usr/bin/plutil -lint "$APP/Contents/Info.plist" >/dev/null
# Ad-hoc signing is for throwaway local builds: macOS keys Accessibility (TCC)
# grants to the signed code requirement, so each rebuild changes the signature
# and requires granting Accessibility again. Set CODESIGN_IDENTITY to a stable
# Developer ID Application identity to keep that trust across rebuilds.
/usr/bin/codesign --force --deep --sign "$CODESIGN_IDENTITY" "$APP"
echo "[package] $APP (identity: $CODESIGN_IDENTITY, icon: $ICON_BUNDLED)"
