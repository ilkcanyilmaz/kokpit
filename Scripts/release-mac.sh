#!/bin/bash
# Build, sign, notarize and package a Kokpit macOS release with its Sparkle appcast.
# See docs/RELEASING.md for the one-time setup.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
    cat <<'EOF'
Usage: Scripts/release-mac.sh <version> [--notes FILE.md] [--dry-run] [--publish]
  <version>        Marketing version, for example 0.2.0
  --notes FILE.md  Release notes shown in the update window and on GitHub
  --dry-run        Ad-hoc signed DMG without notarization or appcast, to check the build
  --publish        Tag HEAD as v<version> and upload the DMG and appcast to a GitHub Release
Environment:
  KOKPIT_SIGN_IDENTITY   Signing identity (default: "Developer ID Application")
  KOKPIT_NOTARY_PROFILE  notarytool keychain profile (default: kokpit-notary)
EOF
}

version="" notes="" dry_run=false publish=false
while (( $# )); do
    case "$1" in
        --notes) notes=${2:?--notes needs a file}; shift ;;
        --dry-run) dry_run=true ;;
        --publish) publish=true ;;
        -h|--help) usage; exit 0 ;;
        -*) usage >&2; exit 2 ;;
        *) [[ -z "$version" ]] || { usage >&2; exit 2; }; version=$1 ;;
    esac
    shift
done
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { usage >&2; exit 2; }
[[ -z "$notes" || -f "$notes" ]] || { echo "Notes file not found: $notes" >&2; exit 1; }
if $dry_run && $publish; then echo "--dry-run cannot be published." >&2; exit 2; fi

repo=https://github.com/ilkcanyilmaz/kokpit
identity=${KOKPIT_SIGN_IDENTITY:-Developer ID Application}
profile=${KOKPIT_NOTARY_PROFILE:-kokpit-notary}
build_number=$(git rev-list --count HEAD)
out="$PWD/build/release/$version"
derived="$PWD/.build"
sparkle="$derived/SourcePackages/artifacts/sparkle/Sparkle/bin"

if ! $dry_run; then
    [[ -z "$(git status --porcelain)" ]] || { echo "Commit or remove local changes first." >&2; exit 1; }
    [[ "$(git branch --show-current)" == main ]] || { echo "Release from main." >&2; exit 1; }
    if git rev-parse -q --verify "refs/tags/v$version" >/dev/null; then
        echo "Tag v$version already exists." >&2; exit 1
    fi
    match=$(security find-identity -v -p codesigning | grep -F "\"$identity" | head -1 || true)
    [[ -n "$match" ]] || { echo "No signing identity matching \"$identity\". See docs/RELEASING.md." >&2; exit 1; }
    team=$(sed -E 's/.*\(([A-Z0-9]{10})\)".*/\1/' <<<"$match")
    xcrun notarytool history --keychain-profile "$profile" >/dev/null \
        || { echo "Notary profile \"$profile\" is missing. See docs/RELEASING.md." >&2; exit 1; }
fi

echo "==> Generating the project and verifying the reviewed packages"
./setup.sh
/usr/bin/python3 Scripts/check-reviewed-packages.py "$derived/SourcePackages/checkouts"
options=(-project Kokpit.xcodeproj -scheme Kokpit -configuration Release -derivedDataPath "$derived"
         -onlyUsePackageVersionsFromResolvedFile -skipPackageUpdates -skipPackagePluginValidation)

key=$(xcodebuild -showBuildSettings "${options[@]}" 2>/dev/null | awk -F' = ' '/ KOKPIT_UPDATE_KEY = /{print $2}')
if ! $dry_run && [[ -z "$key" ]]; then
    echo "KOKPIT_UPDATE_KEY is empty in project.yml. See docs/RELEASING.md." >&2; exit 1
fi
if ! $dry_run && [[ "$("$sparkle/generate_keys" -p 2>/dev/null)" != "$key" ]]; then
    echo "The Sparkle key in your Keychain does not match KOKPIT_UPDATE_KEY." >&2; exit 1
fi

rm -rf "$out"
mkdir -p "$out"
archive="$out/Kokpit.xcarchive"
echo "==> Archiving Kokpit $version ($build_number)"
if $dry_run; then
    signing=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual)
else
    signing=(CODE_SIGN_IDENTITY="$identity" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="$team" OTHER_CODE_SIGN_FLAGS=--timestamp)
fi
xcodebuild archive "${options[@]}" -archivePath "$archive" -destination 'generic/platform=macOS' \
    MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build_number" "${signing[@]}" -quiet

app="$out/export/Kokpit.app"
if $dry_run; then
    mkdir -p "$out/export"
    ditto "$archive/Products/Applications/Kokpit.app" "$app"
else
    cat > "$out/export-options.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Developer ID Application</string>
  <key>teamID</key><string>$team</string>
</dict></plist>
EOF
    xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out/export" -exportOptionsPlist "$out/export-options.plist" -quiet
fi
codesign --verify --deep --strict "$app"

notarize() {
    echo "==> Notarizing $(basename "$1")"
    xcrun notarytool submit "$1" --keychain-profile "$profile" --wait --timeout 30m
}

if ! $dry_run; then
    # Capture first: grep -q closing the pipe early would fail the pipeline under pipefail.
    signature=$(codesign -d --verbose=2 "$app" 2>&1)
    [[ "$signature" == *"flags="*"(runtime)"* ]] || { echo "Hardened Runtime is not enabled." >&2; exit 1; }
    ditto -c -k --keepParent "$app" "$out/Kokpit.zip"
    notarize "$out/Kokpit.zip"
    xcrun stapler staple "$app"
    rm "$out/Kokpit.zip"
fi

echo "==> Building the disk image"
dmg="$out/Kokpit-$version.dmg"
stage="$out/dmg"
mkdir -p "$stage"
ditto "$app" "$stage/Kokpit.app"
ln -s /Applications "$stage/Applications"
if command -v create-dmg >/dev/null; then
    # Finder layout: the app on the left, Applications on the right.
    create-dmg --volname "Kokpit" --window-pos 200 120 --window-size 560 360 --icon-size 128 \
        --icon "Kokpit.app" 150 170 --hide-extension "Kokpit.app" --app-drop-link 410 170 \
        --no-internet-enable "$dmg" "$stage/Kokpit.app" >/dev/null
else
    echo "create-dmg not found; building a plain disk image (brew install create-dmg for the Finder layout)."
    diskutil image create from --format ULFO --volumeName "Kokpit" "$stage" "$dmg" >/dev/null
fi
rm -rf "$stage"

if $dry_run; then
    echo "Dry run ready: $dmg (ad-hoc signed, not notarized, no appcast)."
    exit 0
fi

codesign --sign "$identity" --timestamp "$dmg"
notarize "$dmg"
xcrun stapler staple "$dmg"
spctl --assess --type open --context context:primary-signature -v "$dmg"
spctl --assess --type execute -v "$app"

echo "==> Updating the appcast"
updates="$out/updates"
mkdir -p "$updates"
cp "$dmg" "$updates/"
[[ -z "$notes" ]] || cp "$notes" "$updates/Kokpit-$version.md"
# Keep earlier entries: start from the published feed when there is one.
curl -fsSL "$repo/releases/latest/download/appcast.xml" -o "$updates/appcast.xml" || rm -f "$updates/appcast.xml"
"$sparkle/generate_appcast" --download-url-prefix "$repo/releases/download/v$version/" \
    --link "$repo" --embed-release-notes "$updates"
cp "$updates/appcast.xml" "$out/appcast.xml"

if $publish; then
    echo "==> Publishing v$version"
    git tag -a "v$version" -m "Kokpit $version"
    git push origin "refs/tags/v$version"
    if [[ -n "$notes" ]]; then release_notes=(--notes-file "$notes"); else release_notes=(--generate-notes); fi
    gh release create "v$version" "$dmg" "$out/appcast.xml" --verify-tag --title "Kokpit $version" "${release_notes[@]}"
fi
echo "Ready: $dmg and $out/appcast.xml"
