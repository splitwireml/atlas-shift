# Sourced from the repository root. Keep the camera process offline.
sparkle="$PWD/build/sparkle"
version=2.11.0
archive="$sparkle/Sparkle.tar.xz"
digest=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
mkdir -p "$sparkle"
verify_sparkle() {
    echo "$digest  $1" | shasum -a 256 -c - >/dev/null
}
if [[ ! -f "$archive" ]] || ! verify_sparkle "$archive"; then
    curl -fsSL --retry 3 "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$archive.part"
    verify_sparkle "$archive.part"
    mv "$archive.part" "$archive"
fi
if [[ ! -f "$sparkle/.installed-$digest" || ! -x "$sparkle/bin/generate_appcast" || ! -d "$sparkle/Sparkle.framework" ]]; then
    rm -rf "$sparkle/Sparkle.framework" "$sparkle/bin"
    tar -xf "$archive" -C "$sparkle" Sparkle.framework bin LICENSE
    touch "$sparkle/.installed-$digest"
fi

local_feed="http://127.0.0.1:48321/appcast.xml"
feed="${SHIFT_UPDATE_FEED:-$local_feed}"
if [[ "$feed" == "$local_feed" ]]; then
    [[ "${SIGN_IDENTITY:--}" == "-" ]] || { echo "Use an HTTPS SHIFT_UPDATE_FEED for distribution." >&2; exit 1; }
    account=com.atlas.shift.local
elif [[ "$feed" =~ ^https://[a-zA-Z0-9.-]+(:[0-9]+)?(/[a-zA-Z0-9_~.-]+)*/appcast\.xml$ ]]; then
    account=com.atlas.shift.release
else
    echo "Use an HTTPS update URL ending in /appcast.xml." >&2
    exit 1
fi

sparkle_public_key() {
    if [[ -n "${SHIFT_UPDATE_PUBLIC_KEY:-}" ]]; then
        echo "$SHIFT_UPDATE_PUBLIC_KEY"
        return
    fi
    if [[ "$feed" == "$local_feed" ]]; then
        "$sparkle/bin/generate_keys" --account "$account" >/dev/null
    fi
    "$sparkle/bin/generate_keys" --account "$account" -p
}

embed_updates() {
    local contents="$1" entitlements="$2" key plist="$1/Info.plist" framework="$1/Frameworks/Sparkle.framework"
    key=$(sparkle_public_key)
    [[ "$key" =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo "Missing Sparkle public key for $account" >&2; exit 1; }
    plutil -insert SUFeedURL -string "$feed" "$plist"
    plutil -insert SUPublicEDKey -string "$key" "$plist"
    local setting
    for setting in SUEnableInstallerLauncherService SUEnableDownloaderService SUVerifyUpdateBeforeExtraction SURequireSignedFeed SURequireFeedBundleIdentifier; do
        plutil -insert "$setting" -bool YES "$plist"
    done
    # Local builds follow this Mac's signed releases. Network checks are opt-in for hosted builds.
    local automatic=NO
    if [[ "$feed" == "$local_feed" ]]; then automatic=YES; fi
    plutil -insert SUEnableAutomaticChecks -bool "$automatic" "$plist"
    plutil -insert SUAutomaticallyUpdate -bool YES "$plist"
    plutil -insert SUSendProfileInfo -bool NO "$plist"
    local identifier
    identifier=$(plutil -extract CFBundleIdentifier raw "$plist")
    /usr/libexec/PlistBuddy -c 'Add :com.apple.security.temporary-exception.mach-lookup.global-name array' \
        -c "Add :com.apple.security.temporary-exception.mach-lookup.global-name:0 string $identifier-spks" \
        -c "Add :com.apple.security.temporary-exception.mach-lookup.global-name:1 string $identifier-spki" "$entitlements"

    mkdir -p "$contents/Frameworks"
    ditto "$sparkle/Sparkle.framework" "$framework"
    cp "$sparkle/LICENSE" "$contents/Resources/Sparkle-LICENSE"
    if [[ "$SIGN_IDENTITY" != "-" ]]; then
        local base="$framework/Versions/B"
        codesign -f -s "$SIGN_IDENTITY" -o runtime "$base/XPCServices/Installer.xpc"
        codesign -f -s "$SIGN_IDENTITY" -o runtime --preserve-metadata=entitlements "$base/XPCServices/Downloader.xpc"
        codesign -f -s "$SIGN_IDENTITY" -o runtime "$base/Autoupdate"
        codesign -f -s "$SIGN_IDENTITY" -o runtime "$base/Updater.app"
        codesign -f -s "$SIGN_IDENTITY" -o runtime "$framework"
    fi
}
