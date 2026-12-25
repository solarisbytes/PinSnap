---
name: release
description: PinSnap project workflow for GitHub Releases publishing, version verification, and update-channel operations. Use when the user asks to release/publish a Release, push a v* tag to trigger the workflow, package release artifacts locally, verify that clients can see update.json, or withdraw a problematic stable update. Do not trigger remote publishing for ordinary local builds only.
---

# PinSnap Release Workflow (PinSnap)

Goal: safely and repeatably publish PinSnap via GitHub Releases and ensure clients' `UpdateService` can actually discover the release. Do not use "the workflow is green" as the sole success criterion—clients only recognize `/releases/latest/download/update.json` and the zip it points to.

## Execution Boundaries and Safety Rules (Highest Priority)

1. **External side effects require confirmation**: commit, `git push`, pushing tags, `gh workflow run`, and `gh release create/edit/upload/delete` all write to remote or public state. Before executing, show the user: target version/tag, commit SHA, trigger method (push tag or manual dispatch), and whether it is a prerelease; execute only after explicit user confirmation. If the user explicitly gave a release instruction for this version in this turn, treat it as confirmation for that version's release.
2. **Git safety baseline**: do not modify global/local Git configuration, do not skip hooks with `--no-verify`, and do not force-push or delete remote tags (`--force` / `git push origin :refs/tags/...`). When a released version has a problem, handle it by "moving it out of the stable channel + publishing a new version number", without rewriting published history.
3. **Artifact isolation**: all local artifacts go only under `.build/` (Git-ignored); never commit zips, `.app`, `update.json`, certificates, or key files. Do not print tokens in output.

## Phase 0: Contract and Repository State Preflight (Read-Only)

Check each item before changing versions or running the workflow:

```bash
git status --short
git branch --show-current
git remote get-url origin
git tag --sort=-version:refname | head -10
git ls-remote --tags origin 2>/dev/null | tail -20 || true
gh release list --limit 10 2>/dev/null || true
```

Check and handle the following **cross-file hard contracts** (any change must be synchronized in all three places; if drift is found, stop and explain to the user first):

| Contract Item | Location 1 (client) | Location 2 (packaging/CI) | Expected Value |
| --- | --- | --- | --- |
| Repository slug | `defaultRepositorySlug` and `defaultManifestURLString` in `PinSnap/Update/UpdateService.swift` | `REPOSITORY_SLUG` default in `Scripts/package-release.sh` (CI passes `${{ github.repository }}`) | `solarisbytes/PinSnap` |
| Manifest filename | `defaultManifestURLString` ends with `.../latest/download/update.json` | `package-release.sh` outputs `update.json`; `release.yml` uploads `MANIFEST_PATH` | Fixed filename `update.json` (must not include version) |
| Zip naming | End of `downloadURL` in manifest | `PinSnap-$VERSION.zip` in `package-release.sh` and `PinSnap-${VERSION}.zip` in `release.yml` | Exactly identical |
| Marketing version | `MARKETING_VERSION` in `project.yml` (`Info.plist` binds `$(MARKETING_VERSION)`) | Tag with `v` removed must equal this value; `package-release.sh` refuses packaging on mismatch | Same string |
| Build number | `CURRENT_PROJECT_VERSION` in `project.yml` (`Info.plist` binds `$(CURRENT_PROJECT_VERSION)`) | `release.yml` does not override with `BUILD_NUMBER` / `github.run_number`; script verifies bundle value matches | Same non-negative integer string |

Other checks:
- Is the workspace clean: if there are uncommitted changes, first ask whether to "commit first then release" or "cancel"; do not include unconfirmed changes in the tag.
- `PinSnap/PinSnap.entitlements` includes `com.apple.security.network.client` (otherwise update checks inside App Sandbox fail for release builds).
- `xcodebuild -version` works and `Scripts/package-release.sh` is executable (`test -x`).

## Phase 1: Determine Version Number and Release Channel

- **Version format**: tags use `v` + SemVer, such as `v0.2.0`, `v0.3.0-beta.1`. The underlying `package-release.sh` rejects versions not matching `X.Y.Z[-suffix]` (no two-part `v1.0`).
- **Stable vs prerelease**:
  - Stable (no `-` suffix): after publishing it becomes GitHub `/releases/latest`, and **all older clients with the update module receive a prompt on their next automatic/manual check**. Clearly tell the user this before publishing.
  - Prerelease (with `-`, such as `0.3.0-beta.1`): the workflow adds `--prerelease`, does not enter `/releases/latest`, and does not disturb stable users. To verify the end-to-end auto-check path, prefer validating the workflow with a prerelease + checking the `releases/download/<tag>/update.json` manifest, or explicitly tell the user it will enter stable.
- **Single source of truth for version and build number**: `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml` are the only source of truth. `package-release.sh` requires the release tag version to exactly match `MARKETING_VERSION`; CI no longer overrides the build number with `github.run_number`; after packaging it also asserts bundle `CFBundleShortVersionString` and `CFBundleVersion` match the targets. Before releasing, first change `project.yml` `MARKETING_VERSION` to the target version, increment `CURRENT_PROJECT_VERSION` to a new integer build number (currently released `v0.2.0` corresponds to build `7`), and sync the tag in fixed download URL examples in `README.md` / `README.zh-CN.md` (`check-repo.sh` verifies examples match project version). After a successful local test package, commit `chore(release): bump version to v<version>` and push; the tag must point to this version-sync commit. `make install` on the release branch also automatically gets the same version and build number as the official package (`Release` configuration also enables `PINSNAP_RELEASE_CHANNEL=YES`, Debug keeps `NO`).
- If the user did not provide a version number: suggest one based on the highest version from `git tag --sort=-version:refname` (default patch +1; minor +1 for new features), show it to the user, and **wait for confirmation before executing**.

## Phase 2: Local Pre-Verification Gate (No Remote Push)

Run in order and ensure all pass:

```bash
./Scripts/lint.sh          # SwiftFormat + SwiftLint strict
./Scripts/check-repo.sh    # ShellCheck (including package-release.sh) + actionlint (including release.yml) + plutil + link checks
```

Unit test discipline (important):
- **When someone is using the desktop, do not directly run the full `./Scripts/test.sh` or `verify.sh`**: some existing host tests show real full-screen overlays or floating panels on the desktop. Prefer these **pure-logic/headless targeted tests** (covering this skill's related and core logic):

```bash
xcodebuild test -project PinSnap.xcodeproj -scheme PinSnap -configuration Debug \
  -derivedDataPath .build/DerivedData CODE_SIGN_IDENTITY=- \
  -only-testing:PinSnapTests/UpdateServiceTests \
  -only-testing:PinSnapTests/ExactSizeInputTests \
  -only-testing:PinSnapTests/CaptureExportTests \
  -only-testing:PinSnapTests/GeometryTests \
  -only-testing:PinSnapTests/ScrollStitcherTests
```

- Ensure `PinSnap.xcodeproj` is up to date: if the above `-project` fails or files were added, run `./Scripts/generate-project.sh` first.

Optional but strongly recommended **local test packaging** (writes only `.build/`, no network publishing):

```bash
./Scripts/package-release.sh "v<version>" .build/ReleasePackageTest
python3 -m json.tool .build/ReleasePackageTest/update.json
unzip -l ".build/ReleasePackageTest/PinSnap-<version>.zip" | grep -E "PinSnap.app/|__MACOSX" | head -5
```

Acceptance points: `update.json` `version` == `<version>`, `downloadURL` ends with `.zip` and matches the artifact filename; binary is universal (the script's final `lipo -archs` output includes `arm64 x86_64`); no extra top-level clutter.

## Phase 3: Execute Release (Show Plan to User and Confirm First)

Prefer **Path A (GitHub Actions build/release)** by default to keep artifact environment consistent with CI.

### Path A: GitHub Actions (Recommended)

Prerequisite: confirm the commit to release is already on `origin`. If not pushed, show the commit and run `git push origin <branch>` after user confirmation (never force-push main).

- **Method A1: Push tag trigger** (recommended, explicit tag target):

```bash
git rev-parse HEAD                      # Record and show SHA
git tag -a "v<version>" -m "PinSnap v<version>"
git push origin "v<version>"
```

  If `v<version>` already exists locally or remotely: stop and show the conflict, never overwrite the tag; ask whether to use a different version number or check the release state of the existing tag.

- **Method A2: Manual Actions dispatch (without pre-pushing a local tag)**:

```bash
gh workflow run Release -f version="<version>" --ref <branch>
```

  If the tag does not exist, `gh release create` creates it at `github.sha`.

- **Watch workflow result**:

```bash
gh run list --workflow="Release" --limit 5
gh run watch <run-id> --exit-status     # or gh run view <run-id> --log-failed (inspect full failed steps, not just last lines)
```

  Note: full UI tests on the CI runner do not run in the Release workflow (Release only runs lint + check-repo + build/package); do not assume green CI means real-device UI verification.

### Path B: Local Packaging Then Manual Release (Fallback Only When CI Is Unavailable)

First tell the user the local package is also ad hoc signed and architecture depends on the local script (script fixes `arm64 x86_64`); after confirmation:
1. Run `./Scripts/package-release.sh "v<version>" .build/ReleasePackageManual` to generate artifacts.
2. Use `gh release create "v<version>" .build/ReleasePackageManual/PinSnap-<version>.zip .build/ReleasePackageManual/update.json --target "$(git rev-parse HEAD)" --title "PinSnap v<version>" --notes-file <release notes file>` to create and upload; prereleases must include `--prerelease`.
3. Still fully execute Phase 4 remote acceptance.

## Phase 4: Post-Release Remote Acceptance (Required)

1. **Release and dual-asset existence**:

```bash
gh release view "v<version>" --json tagName,isDraft,isPrerelease,targetCommitish,assets,url
```

   - `isDraft` must be `false`; `isPrerelease` must match the expected channel.
   - `assets` must include **both** `PinSnap-<version>.zip` and `update.json` (without `update.json` clients cannot discover the update at all), and should include the fixed names `PinSnap.zip` and `install-latest.sh` required by README one-line install commands. If the one-line install script changed, test it with `PINSNAP_NO_RESTART=1` under the corresponding README install directory or ask the user to verify the one-line command `curl -fsSL .../releases/latest/download/install-latest.sh | bash`.

2. **Remote `update.json` content acceptance** (curl the release asset directly, independent of GitHub API):

```bash
# Verify stable /releases/latest channel; for prerelease verify releases/download/<tag>/update.json
curl -fsSL "https://github.com/solarisbytes/PinSnap/releases/download/v<version>/update.json" | python3 -m json.tool
```

   - Check `version == <version>`; `downloadURL` points exactly to this tag's zip; `sha256` is 64 hex characters.

3. **Remote zip SHA256 matches manifest** (download to a `.build/` temporary directory for verification, then clean up):

```bash
mkdir -p .build/release-verify
curl -fsSL -o ".build/release-verify/PinSnap-<version>.zip" "<remote downloadURL>"
shasum -a 256 ".build/release-verify/PinSnap-<version>.zip"
# After confirming it matches sha256 in update.json, clean up the temporary download directory:
rm -rf .build/release-verify
```

4. **Client capability prerequisite (must explain clearly to the user)**: released `v0.1.0–v0.1.2` stable packages all include the update-check module and enable auto-check by default, but only show a "download update in browser" prompt; **upgrading to `v0.2.0` for the first time still requires a manual zip, one-line script, or Homebrew install once**; `v0.2.0` is the first to include in-app automatic download, verification, replacement, and restart. Only local Debug builds disable auto-check by default (manual "Check for Updates…" still works); local Release (`make install`) uses `project.yml` version and build number and auto-checks updates.

## Error and Rollback Handling

- **Workflow build fails, Release not created**: diagnose from `gh run view --log-failed`; after fixing code, proceed with a new commit. If the tag has not been published successfully and the user agrees, you may delete the **local** unpushed tag and recreate it; if the tag was already pushed, prefer a patch version bump or handle per user decision, without force-pushing tags by default.
- **Release created but `update.json` missing, content wrong, or zip bad (and not yet fetched as stable by clients)**: after fixing, rerun the Release workflow for the same tag (when rerunning the same commit) or manually overwrite assets with `gh release upload "v<version>" <zip> update.json --clobber`, then rerun Phase 4 acceptance. If the workflow is rerun, confirm the `release.yml` `gh release upload --clobber` branch overwrites assets and the Release remains non-draft.
- **A bad version has entered stable (stable release and `/releases/latest` points to it)**:
  1. **First priority: stop the spread immediately**: move the bad Release out of the `/releases/latest` channel:

     ```bash
     gh release edit "v<bad-version>" --prerelease   # GitHub's /releases/latest automatically skips prereleases
     # Or in an emergency gh release edit "v<bad-version>" --draft (confirm first, execute, and record reason)
     ```

     Immediately verify with `curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/update.json` that `latest` has fallen back to the previous stable version (note GitHub CDN may have brief caching; client `URLRequest` already sets `reloadIgnoringLocalCacheData`).
  2. **Then publish a fixed new version number**: after fixing the issue, release a newer patch version `v<next>` (for example if bad `0.2.0` was pushed, release `0.2.1` to cover all clients that downloaded the cached manifest); confirm with the user before releasing.
  3. **Clients may have already confirmed auto-install of the bad version**: in-app updates require the user to click "Download & Install" to confirm and never silently install in the background, but once confirmed the app downloads, verifies, replaces, and restarts. After discovering a bad version, still immediately move the bad Release out of stable (`--prerelease`) and publish a higher fixed version; tell users who installed the bad version to recover using the one-line script or manual zip overwrite, and do not expect withdrawing the Release alone to roll back an already replaced local app. Clients with only the old browser-download module are unaffected.
- Final report: tag, Release URL, asset list, remote `update.json` measured version, SHA256 verification result, whether it entered the stable channel, and items not verified on real hardware.

## Related Docs and Code Entry Points

- Release workflow: `.github/workflows/release.yml`, `Scripts/package-release.sh`
- Client update checks: `PinSnap/Update/UpdateService.swift`, `UpdateVersion.swift`, `UpdatePromptWindowController.swift`
- Menu entries: `PinSnap/App/StatusBarController.swift`, `PinSnap/App/AppDelegate+Update.swift`
