# Contributing

Thank you for contributing to PinSnap.

1. Read [AGENTS.md](AGENTS.md) for repository execution rules.
2. Run `./Scripts/bootstrap.sh` for first-time setup; use `./Scripts/verify.sh` (or `make verify`) for routine full verification; run `make help` to see all shortcut commands.
3. After modifying `project.yml` or adding/removing source files, run `./Scripts/generate-project.sh`; do not commit the generated `.xcodeproj`.
4. Submit changes via Pull Request and accurately report the automated verification performed and any items still requiring manual real-device verification.

To enable local pre-commit lint explicitly, run `./Scripts/setup-hooks.sh`; CI still guarantees full test coverage.
