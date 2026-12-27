# Releasing the tweaks

People install with one line, which has no quarantine step because `curl` doesn't add that flag:

```bash
curl -fsSL https://github.com/OWNER/NAME/releases/latest/download/install.sh | bash
```

A release is a GitHub release tagged `vX.Y.Z` (not a draft or prerelease) with three files, all made by `tools/build-addon.ts`:

- `install.sh`, from `site/install-addon.sh`, with the versions and checksums filled in.
- `uninstall.sh`, from `site/uninstall.sh`: moves the app and all it keeps to the Trash, after asking. Test: `tools/test-uninstall.sh`.
- `addon.tar.xz` (about 45 MB, nearly all of it the import window): the changed files, Info.plist keys and bytes of Arc's
  executable. Arc and the engine aren't in it. The installer gets them from upstream's release, whose checksum it knows.

## Making one

Download upstream's `ArcMod-arm64.dmg` and its `.sha256` into an empty folder, then from `arc/` (about 90 seconds):

```bash
bun tools/build-addon.ts --release v1.1.0 --repo OWNER/NAME --dmg <the DMG> --sha256 <its checksum> --out <addon> --keep <apps>
```

```bash
tools/test-install-addon.sh <addon> <apps> <the DMG>
```

The tests open nothing. Install it yourself and try it before uploading the three files. To move to a newer ArcMod, merge upstream's
source first, then use that release's DMG; the tweaks still get a version of their own.

## How updates work

- The app compares `ArcModAddonVersion` with the releases of `ArcModAddonRepository` (`mods/local/ReleaseSource.m`).
- Update runs `Contents/Resources/arcmod-addon-install.sh` (`site/addon-update.sh`), which gets the new release's `install.sh`.
- With the right ArcMod already installed, only the add-on is downloaded. `Resources/arcmod-addon` in the app has the
  original bytes of the patched places, so the installer can take the old patches out, check every file against upstream's,
  and put the new ones in. When anything differs, it downloads the DMG instead.
- It refuses when the profile is from a newer engine than the release has, as Chromium would lose data.
- Installs are signed ad hoc on each Mac, so macOS asks for "Arc Safe Storage" again after every update.
- "Install updates by themselves" (`ArcModInstallUpdates`, off until the user turns it on) starts the same installer after the daily check, with
  `ARCMOD_QUIET` (no alerts; the next check tries again) and the `.later` file, so the update goes in when ArcMod is quit and doesn't reopen it.
  Only for shared copies: one built on this Mac would lose its own changes.
- When an update waits for ArcMod to be quit, `ArcModShowUpdateReady` (`UpdateCard.m`) tells Arc's `SoftwareUpdateManager` what Sparkle would:
  `didFindValidUpdate`, `didDownloadUpdate`, `willInstallUpdateOnQuit` with a block. Arc then shows its own "An update is ready!" banner in the sidebar, and
  its click runs our block, which quits ArcMod, lets the installer finish and opens it again. Nothing of Sparkle's downloads or installs.
- After an update, `UpdateCard.m` sets `softwareUpdaterWillRelaunchApp` for one launch. Arc then shows its own "Update Complete!" card once its
  setup is over, if that takes 10 seconds or less (0x102e08220). "See What's New" opens our releases (`tools/update-card-patch.ts`).
