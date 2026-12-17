# Publishing Atlas - Shift

The app, [download site](../website) and release assets live in `splitwireml/atlas-shift`. Only [the cask](../Casks/atlas-shift.rb) goes to `splitwireml/homebrew-tap`.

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
3. Review `dist/<version>/`. Update the cask version and SHA-256 using the **ZIP** checksum. Preserve these exact artifacts. Repackaging changes the checksum. Recheck with `./scripts/verify-release.sh`.
4. Commit the reviewed files and push to main. Run `./scripts/draft-release.sh` with GitHub CLI authenticated. It only uploads the DMG, ZIP, both checksum files and appcast to a draft at the pushed commit.
5. In Actions, run **Verify and publish signed release** on main with the marketing version, without a leading v. It verifies the draft by default. Select **publish** to make the verified draft the latest public release. Do not modify a published version in place.
6. Once the release is live, run `./scripts/publish-cask.sh <version>` with tap write access or use the **Publish Homebrew cask** action with `HOMEBREW_TAP_TOKEN` scoped to writing the tap contents. It checks the latest live ZIP against the cask, then updates just that file. No token is needed in Actions when publishing from the release Mac.

The stable updater URL is [appcast.xml](https://github.com/splitwireml/atlas-shift/releases/latest/download/appcast.xml). It points to a version-specific ZIP. Never edit the feed after signing it. The [developer build](Development.md) uses a different key and loopback address.

## Download page

Configure Pages to use **GitHub Actions**. Changes under `website/` on main deploy automatically. A manual dispatch can redeploy the site. Preview it with `python3 -m http.server --bind 127.0.0.1 --directory website 8000`.

The page queries the latest stable release, prefers the DMG, accepts a versioned ZIP and otherwise links to GitHub Releases. Its static download URL requires the filename `Atlas-Shift.dmg` on every stable release. Keep the artwork and screenshots in `website/assets/` free of personal data.
