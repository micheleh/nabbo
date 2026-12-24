<img src="docs/icon.png" width="128" height="128" alt="Nabbo icon: a small creature peeking over a page">

# Nabbo

A native clipboard manager for macOS 26 or later. Find text, links, images and files in one searchable list. Pin frequently used clips at the top and give each clip as many tags as you like.

[![Download Nabbo for macOS](docs/download.svg)](https://github.com/micheleh/nabbo/releases/latest/download/Nabbo-arm64.dmg)

**Apple Silicon · macOS 26 or later** · [Release notes and SHA-256 checksum](https://github.com/micheleh/nabbo/releases/latest)

Nabbo is provided as is, without warranty. See the [MIT License](LICENSE) for the terms and limits of liability.

## Get started

1. Open the disk image and drag **Nabbo** into Applications. If you already use Nabbo, quit it first and replace the app in its existing location.
2. Open Nabbo from Applications. The app is ad hoc signed and Apple hasn't notarized it. If macOS can't verify the developer, [review Apple's guidance](https://support.apple.com/en-us/102445). Only if you trust the download, go to **System Settings → Privacy & Security → Open Anyway**.
3. On first launch, choose whether to import from CopyQ, then click **Start Saving Clips**. Quitting the welcome screen leaves recording off.
4. Copy something and allow clipboard access when macOS asks. Nabbo starts with new copies and skips anything already on the clipboard.
5. Press **Control + backtick** (⌃\`) or use Nabbo’s menu bar icon. Search, select a clip and press **Return**. Press **⌘V** in the destination app to paste.

You can change the shortcut, start Nabbo at login and adjust the clip limit in Settings. Existing users keep their history and preferences and skip the welcome screen.

### Updates

**What’s New** opens once after each update. To read the release notes again, choose **What’s New** from the menu bar or **Settings → Updates**. The notes are available offline.

Choose **Check for Updates…** from the menu bar or **Settings → Updates → Check Now** at any time, even with automatic updates off.

Both switches in **Settings → Updates** start on.

- **Check for updates automatically** checks GitHub Releases daily. Turning it off pauses automatic downloads and remembers your download preference.
- **Download and install updates automatically** downloads signed updates in the background and installs them when you quit Nabbo. Turn it off to review new versions before installing.

Update checks send no clipboard contents. Public releases are ad hoc signed, so macOS may ask for permissions again after an update. If you want to keep a locally signed build, turn off automatic installation.

### Optional automatic paste

In **Nabbo Settings**, click **Allow…** next to **Paste automatically on Return**. Nabbo needs permission to send ⌘V. On macOS 27.3 this is under **Privacy & Security → System & App Protection Override**. The full override grants broad control of your Mac. You can leave it off and press ⌘V yourself.

Once macOS allows Nabbo to send keystrokes, **Allow…** becomes a toggle. If Nabbo already has full control in System Settings but the button remains after relaunching, try removing just Nabbo with **−** and adding it again with **+**. Select the same copy of Nabbo that you run.

## Bring everything over from CopyQ

Keep CopyQ open in `/Applications/CopyQ.app`. Check **Import all from CopyQ** during setup, or go to **Settings → CopyQ → Import All** any time.

Nabbo reads every tab in order and appends supported clips without changing CopyQ. Pinned clips stay at the top. Duplicates merge their tags and pins, so you can safely repeat an import. The clip limit increases if needed to keep all imported clips alongside existing ones. Settings reports the result, including any unreadable items such as encrypted CopyQ entries.

## Privacy and retention

- **Settings → Privacy → Allow saving passwords and confidential copies** starts off, including after upgrading. Nabbo skips the whole copy if any item is marked confidential or if it recognizes a password manager in front (Apple Passwords, 1Password, Bitwarden or KeePassXC). Turn this on to save those copies encrypted and masked by default. This affects future clipboard changes only. Existing clips, visibility choices and explicit CopyQ imports are unaffected.
- **Other passwords can still be saved.** The frontmost app can change before Nabbo checks, and some apps and browser extensions don’t mark secrets. Nabbo masks likely secrets, but detection can miss them. Hidden values are excluded from text search. Use the eye button for a temporary look or ⌘H to change how a clip is displayed permanently.
- **Pause Recording** from the menu bar or popup before copying something sensitive. Pausing survives a restart. You can still use existing clips and explicitly import from CopyQ. Resuming skips anything copied during the pause.
- The default limit is 500. Pinned and tagged clips are exempt. Drag clips to reorder within each group. When the limit is reached, Nabbo removes unprotected clips from the bottom.
- **Settings → Clear History** keeps pinned and tagged clips unless you explicitly include them. Clearing also discards pending undo history and leaves the system clipboard alone.
- Nabbo stores encrypted history in `~/Library/Application Support/Nabbo` and the encryption key in your login keychain. Nabbo has no cloud sync or analytics. Keep the key if you want to reopen your history.

## Shortcuts

| Key | Action |
|---|---|
| ⌃\` | Open or close Nabbo |
| ⌘, | Open Settings from the popup |
| ↑ / ↓ | Select a clip |
| ↵ / ⇧↵ | Choose a clip with formatting or as plain text |
| ⌘1–⌘9 | Choose one of the first nine results |
| ⌘P / ⌘T | Toggle pin or edit tags |
| # | Search tags |
| ⌥↑ / ⌥↓ | Move a clip within its group |
| ⌘⌫ | Delete a clip or clear the search text. Right-click to delete a filtered result |
| ⌘Z | Restore a deletion for up to five minutes or until quit. If the search changed, undo typing first |
| ⌘H / ⌘R | Toggle hiding or reveal temporarily until the popup closes |
| Esc | Clear search or close the popup |

Resize the popup from its edges or drag the top or bottom bar to move it. Until you quit, Nabbo remembers the popup’s size and position, your search, the selected clip and where you scrolled. If you copy something while the popup is closed, it reopens with the search cleared and the latest copy selected and in view.

## Build and verify

Use Xcode 27 to build for macOS 26 or later. Xcode 26.6 can crash while compiling the settings view. The scripts build for the current Mac’s architecture. Set `SIGN_IDENTITY` to the same signing identity for each build to keep keychain and system permissions stable. Without one the app is ad hoc signed.

```sh
swift test
security find-identity -v -p codesigning
export SIGN_IDENTITY="your signing identity fingerprint"
scripts/build-app.sh                  # dist/Nabbo.app
scripts/package-app.sh                # rebuild app, create and verify a DMG and SHA-256 checksum
swift run nabbo-check snapshot /tmp/nabbo-previews  # synthetic data
swift run nabbo-check import           # read-only CopyQ trial, prints counts and checks only
```

`swift test` keeps test windows transparent and lets clicks pass through. It skips two button tests that require keyboard focus. To see the windows and run every test, use `NABBO_VISIBLE_TESTS=1 swift test`. The release workflow runs the full suite.

Run `swift test --filter SecurityTests` to check history directory permissions, encrypted attachments, rejection of modified files, hidden file paths in search and signed update settings. These tests use temporary histories and generated keys. [GitHub Actions](.github/workflows/tests.yml) runs the default suite, including these checks, on pull requests and pushes to `main`.

## Publish a release

Before tagging, edit [WhatsNew.swift](Sources/NabboUI/WhatsNew.swift). Move the previous release’s highlights into `history` with its version, newest first, and write the new highlights in `current`. The app gets the new version number from the tag.

Push a new `vMAJOR.MINOR.PATCH` tag on the commit you want to release. For example, to publish 0.2.3 from the current commit, run

```sh
git tag v0.2.3
git push origin v0.2.3
```

The [release workflow](.github/workflows/release.yml) runs the tests, sets the app version from the tag, then builds and verifies the Apple Silicon disk image. It publishes `Nabbo-arm64.dmg`, its SHA-256 checksum and the signed Sparkle feed `appcast.xml` to GitHub Releases. The feed and download button follow the latest release. Sparkle compares the commit count in `CFBundleVersion`, so publish each new version from a newer commit.

The workflow uses the `SPARKLE_PRIVATE_KEY` Actions secret to sign both the feed and the disk image. To check which public key matches the local signing key in Keychain, compare the following output with `SUPublicEDKey` in `App/Info.plist`.

```sh
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account app.nabbo.Nabbo -p
```
