#!/bin/sh
# Signs a macOS .app bundle inside-out with Developer ID + Hardened Runtime,
# notarizes with notarytool, staples, verifies, and optionally produces a zip.
#
# Usage:
#   sign-and-notarize.sh --app <path/to/App.app> --identity "<Developer ID Application: ...>" \
#       --notary-profile <keychain-profile> --stage <staging-dir> [--zip-out <path/to/App.zip>]
set -eu

app=""
identity=""
notary_profile=""
stage=""
zip_out=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --app) [ "$#" -ge 2 ] || exit 2; app=$2; shift 2 ;;
        --identity) [ "$#" -ge 2 ] || exit 2; identity=$2; shift 2 ;;
        --notary-profile) [ "$#" -ge 2 ] || exit 2; notary_profile=$2; shift 2 ;;
        --stage) [ "$#" -ge 2 ] || exit 2; stage=$2; shift 2 ;;
        --zip-out) [ "$#" -ge 2 ] || exit 2; zip_out=$2; shift 2 ;;
        *) echo "Unknown argument: $1" >&2; exit 2 ;;
    esac
done

[ -n "$app" ] && [ -n "$identity" ] && [ -n "$notary_profile" ] && [ -n "$stage" ] || {
    echo "Usage: sign-and-notarize.sh --app <App.app> --identity <id> --notary-profile <profile> --stage <dir> [--zip-out <zip>]" >&2
    exit 2
}

case "$identity" in
    'Developer ID Application: '*) ;;
    *) echo "Signing identity must be a Developer ID Application identity." >&2; exit 1 ;;
esac

[ -d "$app" ] || { echo "Missing app bundle: $app" >&2; exit 1; }
[ -d "$stage" ] || { echo "Missing staging directory: $stage" >&2; exit 1; }

sign_item() {
    codesign --force --sign "$identity" --options runtime --timestamp "$1"
}

# 1. Sign nested frameworks inside-out (e.g. Sparkle.framework helpers, XPCs, apps, then the framework).
if [ -d "$app/Contents/Frameworks" ]; then
    for framework in "$app"/Contents/Frameworks/*.framework; do
        [ -e "$framework" ] || continue
        if [ -d "$framework/Versions" ]; then
            for version_dir in "$framework"/Versions/*; do
                [ -d "$version_dir" ] && [ ! -L "$version_dir" ] || continue
                for helper in "$version_dir/Autoupdate" "$version_dir/Updater.app"; do
                    [ -e "$helper" ] && sign_item "$helper"
                done
                if [ -d "$version_dir/XPCServices" ]; then
                    for xpc in "$version_dir"/XPCServices/*.xpc; do
                        [ -e "$xpc" ] && sign_item "$xpc"
                    done
                fi
                for nested_dylib in "$version_dir"/*.dylib; do
                    [ -e "$nested_dylib" ] && sign_item "$nested_dylib"
                done
            done
        fi
        sign_item "$framework"
    done

    # 2. Sign loose dylibs in Contents/Frameworks (e.g. libTwoPaneRuleModels.dylib).
    for dylib in "$app"/Contents/Frameworks/*.dylib; do
        [ -e "$dylib" ] && sign_item "$dylib"
    done
fi

# 3. Sign any top-level XPCServices or Helpers inside the app bundle.
if [ -d "$app/Contents/XPCServices" ]; then
    for xpc in "$app"/Contents/XPCServices/*.xpc; do
        [ -e "$xpc" ] && sign_item "$xpc"
    done
fi
if [ -d "$app/Contents/Helpers" ]; then
    for helper in "$app"/Contents/Helpers/*; do
        [ -e "$helper" ] && sign_item "$helper"
    done
fi

# 4. Sign secondary executables in Contents/MacOS (e.g. bundled CLI tools like `yowah`).
main_exec=""
if [ -f "$app/Contents/Info.plist" ]; then
    main_exec=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$app/Contents/Info.plist" 2>/dev/null || true)
fi
if [ -d "$app/Contents/MacOS" ]; then
    for bin in "$app"/Contents/MacOS/*; do
        [ -f "$bin" ] && [ ! -L "$bin" ] || continue
        base=$(basename "$bin")
        [ "$base" != "$main_exec" ] && sign_item "$bin"
    done
fi

# 5. Sign the outer .app bundle last.
sign_item "$app"

codesign --verify --deep --strict --verbose=2 "$app"

ditto -c -k --keepParent "$app" "$stage/submission.zip"
xcrun notarytool submit "$stage/submission.zip" \
    --keychain-profile "$notary_profile" \
    --wait \
    --output-format plist > "$stage/notary.plist"

status=$(/usr/libexec/PlistBuddy -c 'Print :status' "$stage/notary.plist")
[ "$status" = Accepted ] || { echo "Notarization did not succeed (status: $status)." >&2; exit 1; }

xcrun stapler staple "$app"
xcrun stapler validate "$app"
codesign --verify --deep --strict --verbose=2 "$app"

if [ -n "$zip_out" ]; then
    app_zip="$stage/$(basename "$app" .app).zip"
    ditto -c -k --keepParent "$app" "$app_zip"
    mkdir -p "$(dirname "$zip_out")"
    mv -f "$app_zip" "$zip_out"
fi
