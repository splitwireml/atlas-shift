# Publishing Atlas - Shift

The app, [download site](../website) and release assets live in `splitwireml/atlas-shift`. The [Splitwire tap](https://github.com/splitwireml/homebrew-tap) maintains its own cask and update workflow.

## Signing

Use an Apple silicon Mac with Swift 6, the macOS 26 SDK or later and the release key in Keychain. Sparkle uses the account `com.atlas.shift.release`. The app and verifier pin the public key in [Resources/Sparkle.pub](../Resources/Sparkle.pub). Keep a secure backup of the private key outside the repository. Never regenerate or change it for a routine release. A different key will break updates for existing installations.

For a new distribution channel only, generate its initial key and store the public half with the project.

```sh
source scripts/sparkle.sh
build/sparkle/bin/generate_keys --account com.atlas.shift.release
build/sparkle/bin/generate_keys --account com.atlas.shift.release -p
```

The default build is ad hoc signed. Sparkle signs the appcast and ZIP independently of Apple code signing. For a notarized release, set both `SIGN_IDENTITY` to your Developer ID Application identity and `NOTARY_PROFILE` to the notarytool Keychain profile before packaging. Review the signing disclosure on the site, in the README and release notes when that changes.

## Build and review

1. Set the next three-part marketing version and increase the integer build number in `Resources/Info.plist`. Add `releases/<version>.md`. Run the tests.
2. Run `./scripts/package-release.sh`. It builds a universal app, signs the ZIP and feed, and packages the same bundle in the DMG. If notarization is configured the app is stapled before packaging. This step has no upload to GitHub.
3. Review `dist/<version>/`. Packaging updates [the local cask](../Casks/atlas-shift.rb) with the version and **ZIP** checksum. Include that change in the release commit. Preserve these exact artifacts. Repackaging changes the checksum. Recheck with `./scripts/verify-release.sh`.
4. Commit the reviewed files and push to main. Run `./scripts/draft-release.sh` with GitHub CLI authenticated. It only uploads the DMG, ZIP, both checksum files and appcast to a draft at the pushed commit.
5. After reviewing the draft, run `./scripts/publish-release.sh <version>` with the marketing version, without a leading v. The command waits for GitHub to verify and publish the draft, then requests an immediate Homebrew sync. If the release is already live, use `./scripts/publish-cask.sh <version>` to retry just the sync.
6. To publish through GitHub instead, run **Verify and publish signed release** on main. It verifies the draft by default. Select **publish** to make it the latest public release. The tap picks it up automatically on its next check. Do not modify a published version in place.

## Homebrew automation

[Sync Atlas - Shift](https://github.com/splitwireml/homebrew-tap/actions/workflows/sync-atlas-shift.yml) runs in the tap repository at minutes 11 and 41 of each hour, and on manual request. It uses the tap's built-in GitHub Actions token. Shift needs no cross-repository secret. The tap verifies the signed feed, ZIP signature and SHA-256 before changing only the version and checksum in `Casks/atlas-shift.rb`. It rejects downgrades and changed archives under the same version.

GitHub can [delay scheduled runs or disable the schedule after 60 days of repository inactivity](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#schedule). If the workflow is disabled, re-enable it in the tap’s Actions tab before publishing. The release Mac needs a GitHub CLI login with permission to run both workflows.

The stable updater URL is [appcast.xml](https://github.com/splitwireml/atlas-shift/releases/latest/download/appcast.xml). It points to a version-specific ZIP. Never edit the feed after signing it. The [developer build](Development.md) uses a different key and loopback address.

## Download page

Configure Pages to use **GitHub Actions**. Changes under `website/` on main deploy automatically. A manual dispatch can redeploy the site. Preview it with `python3 -m http.server --bind 127.0.0.1 --directory website 8000`.

The page queries the latest stable release, prefers the DMG, accepts a versioned ZIP and otherwise links to GitHub Releases. Its static download URL requires the filename `Atlas-Shift.dmg` on every stable release. Keep the artwork and screenshots in `website/assets/` free of personal data.
