# Shared functions of the packaging scripts (sourced by make-ide-app.sh and make-app.sh). bash 3.2 compatible.

pk_die() { echo "error: $*" >&2; exit 1; }
pk_note() { echo "==> $*"; }

# pk_build <product>...: release build; sets PK_BIN_DIR. ARCHS="arm64 x86_64" builds a universal binary.
pk_build() {
    local flags=(-c release) a p
    for a in ${ARCHS:-}; do flags+=(--arch "$a"); done
    for p in "$@"; do
        pk_note "swift build ${flags[*]} --product $p"
        (cd "$PK_REPO" && swift build "${flags[@]}" --product "$p") || pk_die "build failed"
    done
    PK_BIN_DIR="$(cd "$PK_REPO" && swift build "${flags[@]}" --show-bin-path)"
}

# pk_install_binary <built executable> <destination>: copies and strips debug and local symbols (STRIP=0 keeps them).
# The -stack_size linker setting (Package.swift: bigStack) is part of the executable, so the copy keeps it.
pk_install_binary() {
    cp "$1" "$2" || pk_die "cannot copy $1"
    if [ "${STRIP:-1}" = "1" ]; then strip -S -x "$2" 2>/dev/null || echo "    (strip failed; keeping symbols)"; fi
}

# pk_copy_resource_bundles <bin-dir> <Contents/Resources>: every SwiftPM resource bundle next to the products.
# (The generated Bundle.module accessor looks in Bundle.main.resourceURL first.)
pk_copy_resource_bundles() {
    local b found=0
    for b in "$1"/*.bundle "$1"/*.resources; do
        [ -d "$b" ] || continue
        cp -R "$b" "$2/" && found=$((found + 1))
        echo "    resource bundle: $(basename "$b")"
    done
    [ $found -gt 0 ] || echo "    (no SwiftPM resource bundles)"
}

# pk_copy_licenses <Packaging-dir> <Contents/Resources>: licence texts of bundled third-party code (SwiftUIX is MIT:
# its notice must travel with every copy of the runtime).
pk_copy_licenses() {
    [ -d "$1/Resources/Licenses" ] || pk_die "no $1/Resources/Licenses (third-party licence texts)"
    mkdir -p "$2/Licenses"
    cp "$1"/Resources/Licenses/* "$2/Licenses/"
    chmod u+w "$2"/Licenses/*
}

# pk_icon <file.icns|file.png> <dest.icns>
pk_icon() {
    case "$1" in
        *.icns) cp "$1" "$2" ;;
        *.png)
            local set s
            set="$(mktemp -d "${TMPDIR:-/tmp}/stalk-iconset.XXXXXX")/icon.iconset"
            mkdir -p "$set"
            for s in 16 32 128 256 512; do
                sips -z $s $s "$1" --out "$set/icon_${s}x${s}.png" >/dev/null || pk_die "sips failed on $1"
                sips -z $((s * 2)) $((s * 2)) "$1" --out "$set/icon_${s}x${s}@2x.png" >/dev/null
            done
            iconutil -c icns "$set" -o "$2" || pk_die "iconutil failed"
            rm -rf "$(dirname "$set")" ;;
        *) pk_die "icon must be .icns or .png: $1" ;;
    esac
}

# Escapes text for a plist <string>.
pk_xml() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

# pk_sign <path> <identity> [entitlements]
# identity "-": ad-hoc (runs on this Mac; set HARDENED=1 to also enable the hardened runtime).
# Otherwise (e.g. "Developer ID Application: Name (TEAMID)"): hardened runtime, secure timestamp, entitlements.
pk_sign() {
    local target="$1" identity="$2" entitlements="${3:-}" args=(--force)
    if [ "$identity" = "-" ]; then
        args+=(--sign -)
        [ "${HARDENED:-0}" = "1" ] && args+=(--options runtime)
    else
        args+=(--sign "$identity" --options runtime --timestamp)
    fi
    if [ -n "$entitlements" ] && { [ "$identity" != "-" ] || [ "${HARDENED:-0}" = "1" ]; }; then
        args+=(--entitlements "$entitlements")
    fi
    local log
    log="$(codesign "${args[@]}" "$target" 2>&1)" || { echo "$log" >&2; pk_die "codesign failed for $target"; }
    # The linker's own ad-hoc signature is always replaced; not worth a line.
    printf '%s\n' "$log" | grep -v 'replacing existing signature' | sed '/^$/d' || true
}

# pk_verify <app>: prints the checks as they are (spctl rejects ad-hoc signatures; that is expected).
pk_verify() {
    pk_note "codesign --verify --deep --strict --verbose=2"
    codesign --verify --deep --strict --verbose=2 "$1" 2>&1 | sed 's/^/    /'
    pk_note "spctl --assess --type execute -vv"
    spctl --assess --type execute -vv "$1" 2>&1 | sed 's/^/    /'
    return 0
}

# pk_notarize <app> <keychain-profile>: submit, wait, staple. The profile is created once with
#   xcrun notarytool store-credentials <profile> --apple-id … --team-id … --password <app-specific password>
pk_notarize() {
    local app="$1" profile="$2" zip
    zip="$(mktemp -d "${TMPDIR:-/tmp}/stalk-notary.XXXXXX")/$(basename "$app" .app).zip"
    pk_note "notarytool submit (profile $profile)"
    ditto -c -k --keepParent "$app" "$zip" || pk_die "ditto failed"
    xcrun notarytool submit "$zip" --keychain-profile "$profile" --wait || pk_die "notarization failed (see: xcrun notarytool log <id> --keychain-profile $profile)"
    xcrun stapler staple "$app" || pk_die "stapler failed"
    xcrun stapler validate "$app"
    rm -rf "$(dirname "$zip")"
}

# pk_archive <app> <zip|dmg>: next to the app.
pk_archive() {
    local app="$1" kind="$2" base
    base="$(dirname "$app")/$(basename "$app" .app)"
    case "$kind" in
        zip) rm -f "$base.zip"; ditto -c -k --keepParent "$app" "$base.zip" && echo "    $base.zip" ;;
        dmg) rm -f "$base.dmg"
             hdiutil create -quiet -volname "$(basename "$app" .app)" -srcfolder "$app" -ov -format UDZO "$base.dmg" && echo "    $base.dmg" ;;
        *) pk_die "unknown archive kind: $kind" ;;
    esac
}

# pk_finish <app> <identity> <entitlements> <notary-profile> <archive-kind>: sign, verify, notarize, archive.
pk_finish() {
    local app="$1" identity="$2" entitlements="$3" profile="$4" archive="$5"
    pk_note "signing ($([ "$identity" = "-" ] && echo "ad-hoc$([ "${HARDENED:-0}" = "1" ] && echo ", hardened runtime")" || echo "$identity"))"
    xattr -cr "$app"
    pk_sign "$app" "$identity" "$entitlements"
    if [ -n "$profile" ]; then
        [ "$identity" != "-" ] || pk_die "notarization needs a Developer ID identity (--sign), not an ad-hoc signature"
        pk_notarize "$app" "$profile"
    else
        echo "    notarization: skipped (no keychain profile given)"
    fi
    pk_verify "$app"
    if [ -n "$archive" ]; then pk_note "archive"; pk_archive "$app" "$archive"; fi
    pk_note "done: $app ($(du -sh "$app" | cut -f1))"
}

# pk_check_packages <STalkRunner> <project>: stops when stalk.lock and Packages/ disagree (missing or modified packages).
pk_check_packages() {
    [ -f "$2/stalk.lock" ] || [ -d "$2/Packages" ] || return 0
    "$1" --check-packages "$2" || pk_die "the packages of $2 do not match stalk.lock (run \`stalk pkg check\` and \`stalk pkg install\` in the project)"
}

# pk_copy_packages <project> <destination project folder>: Packages/ without dot files, whatever .gitignore says.
pk_copy_packages() {
    [ -d "$1/Packages" ] || return 0
    rsync -a --delete --exclude '.*' "$1/Packages/" "$2/Packages/" || pk_die "copying Packages/ failed"
}
