# PinSnap

English | [Simplified Chinese](README.zh-CN.md)

Lightweight native macOS screenshot and pinning tool built with AppKit and ScreenCaptureKit.

## Requirements

- macOS 14.0+

## Install

### Homebrew

```bash
brew trust solarisbytes/tap # only needed on Homebrew versions enforcing Tap Trust
brew install --cask solarisbytes/tap/pinsnap
```

### One-line Script

Install the latest stable release from GitHub Releases (no `sudo` required):

```bash
curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash
```

Install to a custom directory or a specific release:

```bash
# User Applications directory
curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- "$HOME/Applications"

# Specific release URL
curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- /Applications "https://github.com/solarisbytes/PinSnap/releases/download/v0.3.2/PinSnap.zip"
```

You can inspect the installer script before running it: [`Scripts/install-latest.sh`](Scripts/install-latest.sh).

The one-line installer verifies the expected bundle ID, ad hoc signature, and official release `update.json` SHA256 before replacing an existing app. Custom download URLs retain macOS quarantine unless you approve them manually; set `PINSNAP_SHA256` to require a specific archive hash for custom URLs.

Or build and install from source (uses `MARKETING_VERSION` from `project.yml`, then replaces and launches the app):

```bash
make install                            # install and launch /Applications/PinSnap.app
make install INSTALL_DIR=~/Applications # install and launch in a user directory
```

> **Note:** Builds are currently ad hoc signed and not notarized.
>
> - **Gatekeeper blocks first launch ("unidentified developer" or "damaged and can't be opened"):** Browser downloads attach the `com.apple.quarantine` attribute. The recommended [one-line script](#one-line-script) clears quarantine automatically after verifying the official release `update.json` SHA256. If you downloaded the zip manually, either click **Open Anyway** in **System Settings → Privacy & Security** (on macOS 14 and earlier, right-click `PinSnap.app` → **Open** also works), or clear the quarantine attribute in Terminal:
>
>   ```bash
>   xattr -dr com.apple.quarantine /Applications/PinSnap.app
>   ```
>
>   *(If installed elsewhere, replace the path, e.g., `~/Applications/PinSnap.app`.)*
> - **Screen Recording permission:** Because builds are ad hoc signed, the code signature changes on every update and macOS treats the new version as a different app. Homebrew Cask and the one-line installer clear the stale Screen Recording entry when the binary changes during upgrades, and the new version registers itself again on launch; grant Screen Recording permission in **System Settings → Privacy & Security → Screen Recording** and relaunch PinSnap. For manual zip replacement or in-app updates, remove the old PinSnap entry first, then click **Open System Settings** in PinSnap so it re-registers before you grant permission.

To uninstall, delete `PinSnap.app` or run:

```bash
make uninstall                            # removes /Applications/PinSnap.app
make uninstall INSTALL_DIR=~/Applications # removes from a custom directory
```

Uninstall also clears preferences and removes the app container `~/Library/Containers/io.github.solarisbytes.PinSnap` when permitted. macOS protects container folders in Terminal without Full Disk Access; in that case an empty container folder may remain harmlessly and can be deleted in Finder. Screen Recording permission entries in System Settings are managed by macOS and can be removed there if desired.

## Development

Requires Xcode 16.0+ (full installation) and [Homebrew](https://brew.sh). Local development uses ad hoc signing (`Sign to Run Locally`) and does not require an Apple Developer account.

```bash
./Scripts/bootstrap.sh   # Install tools and generate PinSnap.xcodeproj
./Scripts/verify.sh      # Format check, strict lint, static analysis, and tests
make run                 # Build Debug and restart PinSnap
make dev                 # Watch sources, rebuild, and restart on save
make help                # List all Make targets (make dev uses an isolated DerivedData-Dev)
```

`project.yml` is the source of truth; the generated `PinSnap.xcodeproj` is not tracked in Git.

## Release & Updates

- **Automated release:** Push a `v*` tag (e.g., `v0.3.2`) or manually trigger the `Release` workflow in GitHub Actions.
- **Homebrew Tap:** Stable releases automatically update [`solarisbytes/homebrew-tap`](https://github.com/solarisbytes/homebrew-tap) when the `HOMEBREW_TAP_TOKEN` secret is configured.
- **Local package:** `./Scripts/package-release.sh v0.3.2` (outputs to `.build/ReleasePackage/`).
- **Versioning:** `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml` are the single source of truth; release tags must match, and CI does not override them with tag or run-number values. Debug builds keep `PinSnapReleaseChannel=NO` (manual check); Release builds (including `make install`) and official packages use `YES`.
- **Update checks:** Release builds check `update.json` automatically; Debug builds only check manually via the menu bar. Click **Download and Install** in the prompt to let the app download the zip, verify the manifest SHA256 and app signature, request write access to the app's folder if needed, and replace and relaunch itself. Nothing is installed silently in the background; browser download remains available as a fallback.

## CLI / URL Control

Under App Sandbox, PinSnap exposes an allowlisted `pinsnap://` URL scheme (no arbitrary output paths or script execution). You can use the wrapper script:

```bash
./Scripts/pinsnap-cli.sh capture
./Scripts/pinsnap-cli.sh capture-ocr
./Scripts/pinsnap-cli.sh delay 5
./Scripts/pinsnap-cli.sh pin
./Scripts/pinsnap-cli.sh pins toggle   # show | hide | close-all | reopen | restore-mouse
./Scripts/pinsnap-cli.sh whiteboard --color "#1F2937" --width 800 --height 500
./Scripts/pinsnap-cli.sh code-card
```

Delivery is one-way (no synchronous result payload or timeout channel): the script exits with `2` for invalid local arguments, while `0` from `open` only confirms the URL was handed to LaunchServices. Rejected app-side commands are logged by PinSnap. Duplicate query keys, unknown parameters, and output/file paths are rejected.

## Documentation

- [Agent & Contributor Guide](AGENTS.md)
