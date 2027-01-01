# AGENTS.md

## Commands (repo root)

First setup (Xcode 16+, Homebrew): `./Scripts/bootstrap.sh`

```bash
./Scripts/verify.sh --fast   # fail-fast: repo checks -> lint -> build/typecheck -> core tests
./Scripts/fix.sh             # auto-fix changed Swift files before verification
./Scripts/verify.sh          # single full acceptance gate (repo + lint + analyze + full tests)
./Scripts/build.sh [Release] # Debug (default) or Release build
```

## Non-automatable boundaries

1. **Git & remote safety**: never overwrite unrelated work, run destructive git commands (`reset --hard`, force-clean/push, history rewrite), bypass hooks, or commit/push/PR without explicit user approval.
2. **Privacy**: never log, expose, or embed screenshots, OCR text, clipboard contents, or credentials/tokens (structural, entitlement, dependency, and MCP loopback guards are enforced by `Scripts/check-repo.sh`).
3. **Verification honesty**: never depend on physical display layout in tests; explicitly report manual-only or skipped checks as unverified.

## Done gate

Run `./Scripts/fix.sh` then `./Scripts/verify.sh`. Report changed files, commands run, and remaining manual checks.
