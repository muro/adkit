#!/bin/sh
# Shared macOS .app bundler for ADKit apps.
#
# Callers set app config (typically by sourcing scripts/app.env), optionally
# define `app_stage_extras "$tmp"` for app-specific resources/frameworks/plist
# edits, and then source this file:
#   . "$ADKIT_DIR/scripts/bundle-common.sh"
set -eu

: "${APP_NAME:?APP_NAME must be set}"
: "${APP_EXECUTABLE:?APP_EXECUTABLE must be set}"
: "${APP_IDENTITY_FILE:?APP_IDENTITY_FILE must be set}"

APP_EXTRA_BINARIES=${APP_EXTRA_BINARIES:-}
APP_ICON_FILE=${APP_ICON_FILE:-AppIcon}
APP_MIN_MACOS=${APP_MIN_MACOS:-14.0}
APP_DEFAULT_VERSION=${APP_DEFAULT_VERSION:-}
APP_PLIST_GIT_PREFIX=${APP_PLIST_GIT_PREFIX:-}
APP_BUNDLE_STAMP_INPUTS=${APP_BUNDLE_STAMP_INPUTS:-}

mkdir -p .build/clang-module-cache .build/swiftpm-module-cache
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/swiftpm-module-cache"

swift build \
    --cache-path "$PWD/.build/swiftpm-cache" \
    --config-path "$PWD/.build/swiftpm-config" \
    --security-path "$PWD/.build/swiftpm-security" \
    --build-system native \
    --disable-sandbox \
    -c release \
    -debug-info-format none \
    -Xlinker -dead_strip

# Read the same constants compiled into the app; PlistBuddy handles XML escaping.
name=$(sed -n 's/^[[:space:]]*public static let name = "\([^"]*\)"$/\1/p' "$APP_IDENTITY_FILE")
identifier=$(sed -n 's/^[[:space:]]*public static let bundleIdentifier = "\([^"]*\)"$/\1/p' "$APP_IDENTITY_FILE")
identity_version=$(sed -n 's/^[[:space:]]*public static let version = "\([^"]*\)"$/\1/p' "$APP_IDENTITY_FILE")
default_version=${identity_version:-${APP_DEFAULT_VERSION:-0.1.0}}
[ -n "$name" ] && [ -n "$identifier" ] || { echo "Invalid app identity in $APP_IDENTITY_FILE" >&2; exit 1; }

output=${1:-"build/${APP_NAME}.app"}
case "$output" in
    "build/${APP_NAME}.app") ;;
    ".build/release."*/"${APP_NAME}.app")
        stage=${output#\.build/release.}
        stage=${stage%/"${APP_NAME}.app"}
        case "$stage" in *[!a-zA-Z0-9]*|'') echo "Invalid bundle output" >&2; exit 1 ;; esac ;;
    *) echo "Invalid bundle output" >&2; exit 1 ;;
esac

stamp_file=".build/bundle-inputs.sha256"
input_stamp=""
if [ "$output" = "build/${APP_NAME}.app" ] && [ -n "$APP_BUNDLE_STAMP_INPUTS" ]; then
    # shellcheck disable=SC2086
    input_stamp=$(/usr/bin/shasum -a 256 $APP_BUNDLE_STAMP_INPUTS | /usr/bin/shasum -a 256 | awk '{print $1}')
    if [ -x "$output/Contents/MacOS/$APP_EXECUTABLE" ] && [ -f "$stamp_file" ] \
        && [ "$(cat "$stamp_file")" = "$input_stamp" ] \
        && /usr/bin/codesign --verify --deep --strict "$output" >/dev/null 2>&1; then
        exit 0
    fi
fi

tmp="$output.tmp"
rm -rf "$tmp"
mkdir -p "$tmp/Contents/MacOS" "$tmp/Contents/Resources"

cp ".build/release/$APP_EXECUTABLE" "$tmp/Contents/MacOS/$APP_EXECUTABLE"
strip -x "$tmp/Contents/MacOS/$APP_EXECUTABLE"
for extra_bin in $APP_EXTRA_BINARIES; do
    cp ".build/release/$extra_bin" "$tmp/Contents/MacOS/$extra_bin"
    strip -x "$tmp/Contents/MacOS/$extra_bin"
done

cat > "$tmp/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>${APP_EXECUTABLE}</string>
<key>CFBundleIconFile</key><string>${APP_ICON_FILE}</string>
<key>CFBundleIdentifier</key><string></string>
<key>CFBundleName</key><string></string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>${default_version}</string>
<key>LSMinimumSystemVersion</key><string>${APP_MIN_MACOS}</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

git_sha=$(git rev-parse --short HEAD 2>/dev/null || printf 'unknown')
git_count=$(git rev-list --count HEAD 2>/dev/null || printf '1')
if [ -n "$(git status --porcelain 2>/dev/null)" ]; then
    build_status="altered"
else
    build_status="clean"
fi

if [ -n "${APP_VERSION:-}" ]; then
    version="$APP_VERSION"
elif exact_tag=$(git describe --tags --exact-match --match 'v[0-9]*.[0-9]*.[0-9]*' 2>/dev/null); then
    version=${exact_tag#v}
elif desc=$(git describe --tags --long --match 'v[0-9]*.[0-9]*.[0-9]*' 2>/dev/null); then
    # v1.0.0-3-gabcdef -> 1.0.0+3
    tag_and_ahead=${desc%-g*}
    ahead=${tag_and_ahead##*-}
    base_tag=${tag_and_ahead%-*}
    version="${base_tag#v}+${ahead}"
else
    version="$default_version"
fi

if [ "$build_status" = "altered" ]; then
    display_version="$version (altered)"
else
    display_version="$version"
fi

build=${APP_BUILD:-"$git_count"}

/usr/libexec/PlistBuddy -c "Set :CFBundleName $name" "$tmp/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $identifier" "$tmp/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $display_version" "$tmp/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build" "$tmp/Contents/Info.plist"

if [ -n "$APP_PLIST_GIT_PREFIX" ]; then
    /usr/libexec/PlistBuddy -c "Add :${APP_PLIST_GIT_PREFIX}GitCommit string $git_sha" "$tmp/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Add :${APP_PLIST_GIT_PREFIX}BuildStatus string $build_status" "$tmp/Contents/Info.plist"
fi

if command -v app_stage_extras >/dev/null 2>&1; then
    app_stage_extras "$tmp"
fi

codesign --force --deep --sign - "$tmp"
rm -rf "$output"
mv "$tmp" "$output"
if [ -n "$input_stamp" ]; then
    printf '%s\n' "$input_stamp" > "$stamp_file"
fi
