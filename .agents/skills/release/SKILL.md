---
name: release
description: PinSnap workflow for GitHub Releases publishing, version verification, and update-channel operations. Use only when asked to release, publish, package, verify update.json, or withdraw a release. Do not trigger remote publishing for ordinary local builds.
---

# PinSnap Release

A green workflow is not enough: clients only discover updates through `/releases/latest/download/update.json` and the zip it references.

## Remote-side-effect gate

- Before commit, push, tag, workflow dispatch, or `gh release` writes, show version/tag, commit SHA, trigger method, and prerelease status; wait for explicit confirmation.
- Never force-push, delete remote tags, rewrite history, modify Git configuration, skip hooks, or print tokens.
- Artifacts stay under `.build/`; never commit zips, `.app`, `update.json`, certificates, or keys.
- If a bad version reached stable, move it out of stable (`--prerelease`) and publish a higher fix; do not rewrite published history.

## Preflight (read-only)

- Confirm clean `git status --short`, current branch/remote, and that the target commit is on `origin`.
- Version and build number come only from `project.yml` (`MARKETING_VERSION`, `CURRENT_PROJECT_VERSION`); tag `v<version>` must match.
- Run `./Scripts/verify.sh` (includes repo checks, lint, version/entitlements guards, analysis, and full tests). If someone is actively using the desktop (host tests may show real windows), run `./Scripts/verify.sh --fast` or targeted tests instead.

## Publish

- Default path: after confirmation, push `v<version>` or dispatch the Release workflow. If the tag or release already exists, stop and ask; never overwrite it.
- Local fallback only when CI is unavailable: `./Scripts/package-release.sh "v<version>" .build/ReleasePackageManual`, then `gh release create` with `--prerelease` when applicable.
- Stable releases enter `/releases/latest`; prereleases do not.

## Post-release acceptance

- Run `./Scripts/verify-release.sh "v<version>"` (checks GitHub Release metadata/assets, `update.json` channel/version/URL/SHA256, and downloaded zip SHA256).
- Report tag, Release URL, assets, measured manifest version/SHA256, stable-channel status, and any real-device checks not run.

See `README.md`, `.github/workflows/release.yml`, `Scripts/package-release.sh`, `Scripts/verify-release.sh`, and `PinSnap/Update/UpdateService.swift`.
