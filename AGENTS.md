# Workspace Rules

After every code edit in this repository:

1. **Build all release packages** in WSL with `export THEOS=/opt/theos` in `/home/kirill/githublegacy`:
   - Rootful `.deb` (`armv6` + `armv7` + `arm64`): `make package FINALPACKAGE=1`
   - Sideloadable `.ipa`: `make ipa FINALPACKAGE=1 PACKAGE_FORMAT=ipa`
   - Rootless `.deb` (`arm64`): `make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless`
2. **Verify the builds**:
   - All three commands exit with code `0`.
   - No new compiler warnings in edited files.
   - `scripts/bind-armv6.py` completes with `0 diagnostics`.
3. **Commit locally if everything passes**:
   - Check `git status` to make sure only intended changes are present.
   - Create a local git commit with a concise English imperative message matching the repository's commit style.
   - Never run `git push` unless explicitly asked by the user.
4. **Report** the built package paths in `.theos/packages/` and the new commit hash.

## Code Style

- Do not add explanatory comments (`//`, `/* ... */`, `#`) in source files, scripts, or Makefiles. Keep code self-documenting.
