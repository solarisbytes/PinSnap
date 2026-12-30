# AGENTS.md

## Commands (run from repo root)

First setup (Xcode 16+, Homebrew): `./Scripts/bootstrap.sh`

```bash
./Scripts/verify.sh --fast   # fail-fast: static checks -> Swift build/typecheck -> core tests
./Scripts/fix.sh             # auto-fix changed Swift files
./Scripts/verify.sh          # single full acceptance gate (repo + lint + analyze + full tests)
./Scripts/build.sh           # Debug build; `./Scripts/build.sh Release` for Release
./Scripts/test.sh            # full unit tests only
```

## Fatal boundaries

1. **Git / remote safety**: never overwrite unrelated work; no `git reset --hard`, force-clean, history rewrite, force-push, hook bypass, or commit/push/PR without explicit request.
2. **Privacy / permission safety**: never log, commit, or expose screenshots, OCR text, clipboard contents, or tokens; never weaken sandbox/ATS/entitlements, add runtime third-party dependencies, or bind MCP beyond IPv4 loopback `127.0.0.1`.
3. **Test honesty**: never touch the real clipboard, trigger real permission dialogs, depend on physical display layout, or use fixed sleeps to synchronize tests; report manual-only checks as unverified.

## Completion

- Run `./Scripts/fix.sh`, then the single acceptance gate `./Scripts/verify.sh`.
- Report changed files, commands actually run, and items that still require manual verification.
