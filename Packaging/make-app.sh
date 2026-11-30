#!/bin/bash
# Turns an s-talk project directory into a standalone application (runtime + project, no IDE).
#
#   Packaging/make-app.sh <project-dir> --name "Memo" [options]
#
#   --name NAME            application name (menu bar, Finder). Default: the directory name without "NN_"
#   --bundle-id ID         bundle identifier (default com.example.<name>; choose your own before distributing)
#   --version V            version shown in About (default 1.0);  --build N  build number (default 1)
#   --icon FILE            .icns, or a square .png (1024x1024 recommended). Default: a generic s-talk app icon
#   --output DIR           where to put NAME.app (default: dist/ in the repository, else the current directory)
#   --sign IDENTITY        "-" = ad-hoc (default). A "Developer ID Application: …" identity signs with the
#                          hardened runtime, a timestamp and entitlements
#   --entitlements FILE    entitlements for a Developer ID signature (default Packaging/entitlements.plist)
#   --notarize PROFILE     notarytool keychain profile: submit, wait, staple (also: NOTARY_PROFILE)
#   --keep-running         do not quit when the last window closes
#   --copyright TEXT       NSHumanReadableCopyright
#   --exclude PATTERN      do not copy matching files (repeatable). Dot files and the patterns in the
#                          project's .gitignore are always left out, except Packages/, which is always copied
#   --zip | --dmg          also make NAME.zip / NAME.dmg
#   --runner FILE          a built STalkRunner executable (default: build it with `swift build -c release`)
# Environment: HARDENED=1 (hardened runtime with the ad-hoc signature), STRIP=0 (keep symbols),
#   ARCHS="arm64 x86_64" (universal binary), SIGN_IDENTITY, NOTARY_PROFILE.
#
# The project is copied to NAME.app/Contents/Resources/Project and loaded at launch like
# `sys fileInDirectory:` (packages first, class files next, main.st last). When the project has a stalk.lock,
# the build stops unless Packages/ matches it (same check as `stalk pkg check`, without the collision check).
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/lib.sh"

project="" name="" bundle_id="" version="1.0" build_number="1" icon="" out="" identity="${SIGN_IDENTITY:--}"
entitlements="$here/entitlements.plist" profile="${NOTARY_PROFILE:-}" keep_running=0 copyright="" archive="" runner=""
excludes=()
while [ $# -gt 0 ]; do
    case "$1" in
        --name) name="$2"; shift ;;
        --bundle-id) bundle_id="$2"; shift ;;
        --version) version="$2"; shift ;;
        --build) build_number="$2"; shift ;;
        --icon) icon="$2"; shift ;;
        --output) out="$2"; shift ;;
        --sign) identity="$2"; shift ;;
        --entitlements) entitlements="$2"; shift ;;
        --notarize) profile="$2"; shift ;;
        --keep-running) keep_running=1 ;;
        --copyright) copyright="$2"; shift ;;
        --exclude) excludes+=("$2"); shift ;;
        --zip) archive=zip ;;
        --dmg) archive=dmg ;;
        --runner) runner="$2"; shift ;;
        -h|--help) sed -n '2,26p' "$0"; exit 0 ;;
        -*) pk_die "unknown option: $1" ;;
        *) [ -z "$project" ] || pk_die "more than one project directory"; project="$1" ;;
    esac
    shift
done
[ -n "$project" ] || { sed -n '2,26p' "$0"; exit 2; }
[ -d "$project" ] || pk_die "not a directory: $project"
project="$(cd "$project" && pwd)"
ls "$project"/*.st >/dev/null 2>&1 || pk_die "no .st files in $project"
[ -f "$project/main.st" ] || echo "warning: $project has no main.st (nothing opens a window at launch?)" >&2

[ -n "$name" ] || name="$(basename "$project" | sed 's/^[0-9]*_//')"
case "$name" in */*|.*|"") pk_die "invalid application name: $name" ;; esac
if [ -z "$bundle_id" ]; then
    safe="$(printf '%s' "$name" | LC_ALL=C sed 's/[^A-Za-z0-9.-]/-/g; s/^-*//; s/-*$//')"
    bundle_id="com.example.${safe:-stalk-app}"
    echo "note: using the placeholder bundle identifier $bundle_id (pass --bundle-id before distributing)"
fi
printf '%s' "$bundle_id" | LC_ALL=C grep -Eq '^[A-Za-z0-9.-]+$' || pk_die "bundle identifier may contain only letters, digits, '-' and '.': $bundle_id"

# The runtime: given, or built from the repository this script lives in.
if [ -z "$runner" ]; then
    PK_REPO="$(cd "$here/.." && pwd)"
    [ -f "$PK_REPO/Package.swift" ] || pk_die "no --runner given and $PK_REPO is not the s-talk repository"
    pk_build STalkRunner
    runner="$PK_BIN_DIR/STalkRunner"
fi
[ -x "$runner" ] || pk_die "runner not found: $runner"
runner_dir="$(cd "$(dirname "$runner")" && pwd)"
pk_check_packages "$runner" "$project"

if [ -z "$out" ]; then
    if [ -f "$here/../Package.swift" ]; then out="$here/../dist"; else out="$PWD"; fi
fi
mkdir -p "$out"
app="$(cd "$out" && pwd)/$name.app"
pk_note "assembling $app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Project"
pk_install_binary "$runner" "$app/Contents/MacOS/$name"
pk_copy_resource_bundles "$runner_dir" "$app/Contents/Resources"
pk_copy_licenses "$here" "$app/Contents/Resources"
pk_icon "${icon:-$here/Resources/app-default.icns}" "$app/Contents/Resources/AppIcon.icns"

# The project, without dot files, ignored files and excluded patterns.
rs=(-a --exclude '.*')
[ -f "$project/.gitignore" ] && rs+=(--exclude-from "$project/.gitignore")
for p in ${excludes[@]+"${excludes[@]}"}; do rs+=(--exclude "$p"); done
rsync "${rs[@]}" "$project/" "$app/Contents/Resources/Project/" || pk_die "copying the project failed"
# Packages/ always goes in, even when .gitignore lists it (dot files stay out).
pk_copy_packages "$project" "$app/Contents/Resources/Project"
(cd "$app/Contents/Resources/Project" && find . -type f | sed 's|^\./|    project: |' | sort)

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>$(pk_xml "$name")</string>
    <key>CFBundleIdentifier</key><string>$(pk_xml "$bundle_id")</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>$(pk_xml "$name")</string>
    <key>CFBundleDisplayName</key><string>$(pk_xml "$name")</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$(pk_xml "$version")</string>
    <key>CFBundleVersion</key><string>$(pk_xml "$build_number")</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHumanReadableCopyright</key><string>$(pk_xml "$copyright")</string>
    <key>STalkProject</key><string>Project</string>
    <key>STalkQuitWhenLastWindowCloses</key><$([ $keep_running = 1 ] && echo false || echo true)/>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist" >/dev/null || pk_die "Info.plist is not valid"

pk_finish "$app" "$identity" "$entitlements" "$profile" "$archive"
