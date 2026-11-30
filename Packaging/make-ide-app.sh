#!/bin/bash
# Builds the s-talk IDE as a double-clickable application: dist/s-talk.app
#
#   Packaging/make-ide-app.sh [--output dir] [--sign identity] [--entitlements file] [--zip|--dmg] [--no-build]
#
# Environment:
#   STALK_BUNDLE_ID   bundle identifier (default com.mamipress.s-talk.ide)
#   STALK_VERSION     CFBundleShortVersionString (default 0.5.0);  STALK_BUILD  CFBundleVersion (default 1)
#   SIGN_IDENTITY     same as --sign. "-" (default) signs ad-hoc; a "Developer ID Application: …" identity
#                     signs with the hardened runtime, a timestamp and Packaging/entitlements-ide.plist
#   HARDENED=1        hardened runtime also for the ad-hoc signature (for testing)
#   NOTARY_PROFILE    notarytool keychain profile: submit, wait and staple (needs a Developer ID signature)
#   STRIP=0           keep debug and local symbols in the executables
#   ARCHS             e.g. "arm64 x86_64" for a universal binary (default: this Mac's architecture)
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
PK_REPO="$(cd "$here/.." && pwd)"
. "$here/lib.sh"

out="$PK_REPO/dist"
identity="${SIGN_IDENTITY:--}"
archive=""
build=1
entitlements="$here/entitlements-ide.plist"
while [ $# -gt 0 ]; do
    case "$1" in
        --output) out="$2"; shift ;;
        --sign) identity="$2"; shift ;;
        --entitlements) entitlements="$2"; shift ;;
        --zip) archive=zip ;;
        --dmg) archive=dmg ;;
        --no-build) build=0 ;;
        -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
        *) pk_die "unknown option: $1" ;;
    esac
    shift
done
bundle_id="${STALK_BUNDLE_ID:-com.mamipress.s-talk.ide}"
version="${STALK_VERSION:-0.5.0}"
build_number="${STALK_BUILD:-1}"

if [ $build = 1 ]; then pk_build STalkApp STalkRunner; else PK_BIN_DIR="$(cd "$PK_REPO" && swift build -c release --show-bin-path)"; fi
[ -x "$PK_BIN_DIR/STalkApp" ] || pk_die "no $PK_BIN_DIR/STalkApp"

mkdir -p "$out"
app="$(cd "$out" && pwd)/s-talk.app"
pk_note "assembling $app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers"
pk_install_binary "$PK_BIN_DIR/STalkApp" "$app/Contents/MacOS/s-talk"
cp "$here/Resources/s-talk.icns" "$app/Contents/Resources/s-talk.icns"
pk_copy_resource_bundles "$PK_BIN_DIR" "$app/Contents/Resources"
pk_copy_licenses "$here" "$app/Contents/Resources"
# File ▸ Export as Application…: the runtime and the packaging script travel inside the IDE.
pk_install_binary "$PK_BIN_DIR/STalkRunner" "$app/Contents/Helpers/STalkRunner"
mkdir -p "$app/Contents/Resources/Packaging/Resources/Licenses"
cp "$here/make-app.sh" "$here/lib.sh" "$here/entitlements.plist" "$app/Contents/Resources/Packaging/"
cp "$here/Resources/app-default.icns" "$app/Contents/Resources/Packaging/Resources/"
cp "$here"/Resources/Licenses/* "$app/Contents/Resources/Packaging/Resources/Licenses/"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>s-talk</string>
    <key>CFBundleIdentifier</key><string>$(pk_xml "$bundle_id")</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>s-talk</string>
    <key>CFBundleDisplayName</key><string>s-talk</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$(pk_xml "$version")</string>
    <key>CFBundleVersion</key><string>$(pk_xml "$build_number")</string>
    <key>CFBundleIconFile</key><string>s-talk</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSSupportsAutomaticTermination</key><false/>
    <key>NSSupportsSuddenTermination</key><false/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>s-talk Source</string>
            <key>CFBundleTypeRole</key><string>Editor</string>
            <key>LSHandlerRank</key><string>Owner</string>
            <key>LSItemContentTypes</key><array><string>com.mamipress.s-talk.source</string></array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key><string>s-talk UI</string>
            <key>CFBundleTypeRole</key><string>Editor</string>
            <key>LSHandlerRank</key><string>Owner</string>
            <key>LSItemContentTypes</key><array><string>com.mamipress.s-talk.ui</string></array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key><string>s-talk Project Folder</string>
            <key>CFBundleTypeRole</key><string>Editor</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key><array><string>public.folder</string></array>
        </dict>
    </array>
    <key>UTExportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeIdentifier</key><string>com.mamipress.s-talk.source</string>
            <key>UTTypeDescription</key><string>s-talk Source</string>
            <key>UTTypeConformsTo</key><array><string>public.source-code</string></array>
            <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>st</string></array></dict>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key><string>com.mamipress.s-talk.ui</string>
            <key>UTTypeDescription</key><string>s-talk UI</string>
            <key>UTTypeConformsTo</key><array><string>public.json</string></array>
            <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>stui</string></array></dict>
        </dict>
    </array>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist" >/dev/null || pk_die "Info.plist is not valid"

# Nested code is signed first, then the bundle.
xattr -cr "$app"
pk_sign "$app/Contents/Helpers/STalkRunner" "$identity" "$here/entitlements.plist"
pk_finish "$app" "$identity" "$entitlements" "${NOTARY_PROFILE:-}" "$archive"
