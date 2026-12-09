#!/bin/sh
# Shared release driver for ADKit apps.
#
# Supports two workflows:
#   APP_RELEASE_MODE=notarize-zip (default):
#     Builds into a validated .build/release.XXXXXXXX staging directory,
#     Developer-ID signs, notarizes, staples, and writes build/<App>-release.zip
#     (plus optional update.json if AD_UPDATE_KEY and APP_UPDATE_URL_TEMPLATE are set).
#
#   APP_RELEASE_MODE=github-release:
#     Computes the next vX.Y.Z version, stamps APP_IDENTITY_FILE, runs scripts/check.sh,
#     bundles into .build/release.XXXXXXXX, signs & notarizes (when credentials are set
#     or APP_REQUIRE_NOTARIZE=1), creates the GitHub Release, optionally signs update.json,
#     and updates the Homebrew tap cask if APP_HOMEBREW_CASK is configured.
set -eu

: "${APP_NAME:?APP_NAME must be set}"
: "${ADKIT_DIR:?ADKIT_DIR must be set}"

APP_RELEASE_MODE=${APP_RELEASE_MODE:-notarize-zip}
APP_SIGN_IDENTITY_VAR=${APP_SIGN_IDENTITY_VAR:-AD_SIGN_IDENTITY}
APP_NOTARY_PROFILE_VAR=${APP_NOTARY_PROFILE_VAR:-AD_NOTARY_PROFILE}
APP_RELEASE_ZIP=${APP_RELEASE_ZIP:-"build/${APP_NAME}-release.zip"}
APP_REQUIRE_NOTARIZE=${APP_REQUIRE_NOTARIZE:-1}
APP_HOMEBREW_CASK=${APP_HOMEBREW_CASK:-}
APP_UPDATE_URL_TEMPLATE=${APP_UPDATE_URL_TEMPLATE:-}
APP_UPDATE_KEY_SPEC=${APP_UPDATE_KEY_SPEC:-}

resolve_env() {
    eval "printf '%s' \"\${$1:-}\""
}

sign_identity=$(resolve_env "$APP_SIGN_IDENTITY_VAR")
[ -n "$sign_identity" ] || sign_identity=${AD_SIGN_IDENTITY:-}
notary_profile=$(resolve_env "$APP_NOTARY_PROFILE_VAR")
[ -n "$notary_profile" ] || notary_profile=${AD_NOTARY_PROFILE:-}

require_signing_credentials() {
    if [ -z "$sign_identity" ] || [ -z "$notary_profile" ]; then
        echo "Release needs $APP_SIGN_IDENTITY_VAR (Developer ID Application identity) and $APP_NOTARY_PROFILE_VAR (notarytool Keychain profile)." >&2
        exit 1
    fi
    case "$sign_identity" in
        'Developer ID Application: '*) ;;
        *) echo "$APP_SIGN_IDENTITY_VAR must be a Developer ID Application identity." >&2; exit 1 ;;
    esac
}

stage=""
valid_stage() {
    case "$stage" in
        .build/release.*) suffix=${stage#\.build/release.} ;;
        *) return 1 ;;
    esac
    case "$suffix" in ''|*[!a-zA-Z0-9]*) return 1 ;; esac
    [ ! -L .build ] && [ ! -L "$stage" ] && [ -d "$stage" ] || return 1
    repo=$(pwd -P) || return 1
    build_dir=$(cd .build && pwd -P) || return 1
    actual=$(cd "$stage" && pwd -P) || return 1
    [ "$build_dir" = "$repo/.build" ] && [ "$actual" = "$build_dir/release.$suffix" ]
}

create_stage() {
    mkdir -p .build build
    stage=$(mktemp -d .build/release.XXXXXXXX)
    valid_stage || { echo 'Invalid release staging directory.' >&2; exit 1; }
    cleanup() {
        if valid_stage; then rm -rf "$stage"; else echo 'Refusing invalid release staging cleanup.' >&2; fi
    }
    trap cleanup EXIT HUP INT TERM
}

if [ "$APP_RELEASE_MODE" = "notarize-zip" ]; then
    require_signing_credentials
    create_stage
    app="$stage/${APP_NAME}.app"
    scripts/bundle.sh "$app"
    "$ADKIT_DIR/scripts/sign-and-notarize.sh" \
        --app "$app" \
        --identity "$sign_identity" \
        --notary-profile "$notary_profile" \
        --stage "$stage" \
        --zip-out "$APP_RELEASE_ZIP"
    echo "Release ready: $APP_RELEASE_ZIP"
    exit 0
fi

# --- github-release mode ---
usage() {
    cat <<EOF
Usage: scripts/release.sh [--auto|--patch|--minor|--major|X.Y.Z] [--dry-run] [--skip-notarize]

Auto-computes the next vX.Y.Z version (starting at 1.0.0), runs checks,
bundles ${APP_NAME}.app, signs & notarizes (unless --skip-notarize), creates a
GitHub Release, and updates homebrew-tap if configured.

Environment:
  $APP_SIGN_IDENTITY_VAR   Developer ID Application identity (or AD_SIGN_IDENTITY)
  $APP_NOTARY_PROFILE_VAR  notarytool Keychain profile (or AD_NOTARY_PROFILE)
  TAP_DIR                  Path to local homebrew-tap checkout (default: \$HOME/develop/homebrew-tap)
EOF
}

bump="auto"
explicit_version=""
dry_run=0
skip_notarize=0

for arg in "$@"; do
    case "$arg" in
        --auto) bump="auto" ;;
        --patch) bump="patch" ;;
        --minor) bump="minor" ;;
        --major) bump="major" ;;
        --dry-run) dry_run=1 ;;
        --skip-notarize) skip_notarize=1 ;;
        -h|--help) usage; exit 0 ;;
        [0-9]*.[0-9]*.[0-9]*) explicit_version="$arg" ;;
        *) echo "Unknown argument: $arg" >&2; usage >&2; exit 1 ;;
    esac
done

latest_tag=$(git tag -l 'v[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname | head -n 1 || true)
reason=""

if [ -n "$explicit_version" ]; then
    version="$explicit_version"
    reason="explicit version"
elif [ -z "$latest_tag" ]; then
    version="1.0.0"
    reason="initial release"
else
    base=${latest_tag#v}
    major=$(printf '%s' "$base" | cut -d. -f1)
    minor=$(printf '%s' "$base" | cut -d. -f2)
    patch=$(printf '%s' "$base" | cut -d. -f3)

    if [ "$bump" = "auto" ]; then
        commits=$(git log "${latest_tag}..HEAD" --format='%s%n%b')
        subjects=$(git log "${latest_tag}..HEAD" --format='%s')
        added_lines=$(git diff --numstat "${latest_tag}..HEAD" -- Sources/ | awk '{s+=$1} END {print s+0}')

        if printf '%s\n' "$commits" | grep -Eiq '(^BREAKING CHANGE:|^[a-z]+(\([^)]*\))?!:|^breaking:)'; then
            bump="major"
            reason="breaking change commit"
        elif printf '%s\n' "$subjects" | grep -Eiq '^(Add |feat:|feat\()'; then
            if [ "$minor" -ge 9 ]; then
                bump="major"
                reason="feature commit at minor >= 9"
            else
                bump="minor"
                reason="feature commit (Add/feat)"
            fi
        elif [ "$added_lines" -ge 500 ]; then
            if [ "$minor" -ge 9 ]; then
                bump="major"
                reason="${added_lines} lines added in Sources/ at minor >= 9"
            else
                bump="minor"
                reason="${added_lines} lines added in Sources/"
            fi
        else
            bump="patch"
            reason="fixes/maintenance (${added_lines} lines added in Sources/)"
        fi
    else
        reason="manual --$bump"
    fi

    case "$bump" in
        major) version="$((major + 1)).0.0" ;;
        minor) version="${major}.$((minor + 1)).0" ;;
        patch) version="${major}.${minor}.$((patch + 1))" ;;
    esac
fi

tag="v$version"
build=$(git rev-list --count HEAD)
tap_dir=${TAP_DIR:-"$HOME/develop/homebrew-tap"}
cask_file=""
if [ -n "$APP_HOMEBREW_CASK" ]; then
    cask_file="$tap_dir/Casks/$APP_HOMEBREW_CASK"
fi

echo "Latest tag:   ${latest_tag:-<none>}"
echo "Next release: $version (tag $tag, build $build) — $reason"
[ -n "$cask_file" ] && echo "Homebrew tap: $cask_file"

if [ "$dry_run" -eq 1 ]; then
    echo "Dry run complete; no changes made."
    exit 0
fi

if [ "$skip_notarize" -eq 0 ] && [ "$APP_REQUIRE_NOTARIZE" = "1" ]; then
    require_signing_credentials
fi

command -v gh >/dev/null 2>&1 || { echo "gh CLI is required (brew install gh)" >&2; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "gh is not authenticated; run 'gh auth login'" >&2; exit 1; }

if [ -n "$(git status --porcelain)" ]; then
    echo "Working tree has uncommitted changes. Commit or stash them first." >&2
    exit 1
fi

if git rev-parse "$tag" >/dev/null 2>&1; then
    echo "Tag $tag already exists." >&2
    exit 1
fi

if [ -n "$cask_file" ]; then
    [ -f "$cask_file" ] || { echo "Cask file not found: $cask_file" >&2; exit 1; }
    [ -z "$(git -C "$tap_dir" status --porcelain)" ] || { echo "Homebrew tap working tree is dirty: $tap_dir" >&2; exit 1; }
fi

if [ -n "${APP_IDENTITY_FILE:-}" ] && [ -f "$APP_IDENTITY_FILE" ]; then
    current_identity_version=$(sed -n 's/^[[:space:]]*public static let version = "\([^"]*\)"$/\1/p' "$APP_IDENTITY_FILE")
    if [ -n "$current_identity_version" ] && [ "$current_identity_version" != "$version" ]; then
        python3 - "$APP_IDENTITY_FILE" "$version" <<'PY'
import re, sys
path, version = sys.argv[1], sys.argv[2]
text = open(path, "r", encoding="utf-8").read()
text, n = re.subn(r'(?m)^(\s*public static let version = )"[^"]+"', rf'\1"{version}"', text, count=1)
if n != 1:
    sys.exit(f"Failed to update version in {path}")
open(path, "w", encoding="utf-8").write(text)
PY
        git add "$APP_IDENTITY_FILE"
        git commit -m "Bump version to $version"
    fi
fi

scripts/check.sh
create_stage
app="$stage/${APP_NAME}.app"
APP_VERSION="$version" APP_BUILD="$build" scripts/bundle.sh "$app"

zip_path="$stage/${APP_NAME}-${version}.zip"
if [ "$skip_notarize" -eq 0 ] && [ -n "$sign_identity" ] && [ -n "$notary_profile" ]; then
    "$ADKIT_DIR/scripts/sign-and-notarize.sh" \
        --app "$app" \
        --identity "$sign_identity" \
        --notary-profile "$notary_profile" \
        --stage "$stage" \
        --zip-out "$zip_path"
else
    ditto -c -k --keepParent "$app" "$zip_path"
fi

sha256=$(shasum -a 256 "$zip_path" | awk '{print $1}')

release_assets="$zip_path"
if [ -n "$APP_UPDATE_KEY_SPEC" ] && [ -n "$APP_UPDATE_URL_TEMPLATE" ]; then
    download_url=$(printf '%s' "$APP_UPDATE_URL_TEMPLATE" | sed "s|{version}|$version|g; s|{tag}|$tag|g")
    manifest_path="$stage/update.json"
    swift "$ADKIT_DIR/scripts/sign-update.swift" sign \
        --zip "$zip_path" \
        --version "$version" \
        --build "$build" \
        --url "$download_url" \
        --key "$APP_UPDATE_KEY_SPEC" \
        --out "$manifest_path"
    release_assets="$zip_path $manifest_path"
fi

git tag -a "$tag" -m "${APP_NAME} $version"
git push origin HEAD "$tag"
# shellcheck disable=SC2086
gh release create "$tag" $release_assets \
    --title "${APP_NAME} $version" \
    --generate-notes

if [ -n "$cask_file" ]; then
    git -C "$tap_dir" pull --ff-only
    python3 - "$cask_file" "$version" "$sha256" <<'PY'
import re, sys
path, version, sha256 = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(path, "r", encoding="utf-8").read()
text, n1 = re.subn(r'(?m)^(\s*version\s+)"[^"]+"', rf'\1"{version}"', text, count=1)
text, n2 = re.subn(r'(?m)^(\s*sha256\s+)"[^"]+"', rf'\1"{sha256}"', text, count=1)
if n1 != 1 or n2 != 1:
    sys.exit(f"Failed to update version/sha256 in {path}")
open(path, "w", encoding="utf-8").write(text)
PY
    git -C "$tap_dir" add "Casks/$APP_HOMEBREW_CASK"
    git -C "$tap_dir" commit -m "$(basename "$APP_HOMEBREW_CASK" .rb) $version"
    git -C "$tap_dir" push origin HEAD
fi

echo "Released ${APP_NAME} $version ($sha256)"
