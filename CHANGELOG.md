# Changelog

## [0.1.0] - unreleased

First public proof of concept: the official OpenCode CLI/TUI running natively in
Termux on Android/arm64 without proot.

### Added

- `scripts/opencode`: launcher that starts a local OpenCode server through
  Termux's glibc loader and connects the CLI/TUI with `--server`.
- `scripts/opencode-pty`: stable PTY-helper entry point that patches the newest
  downloaded glibc helper with `patchelf` on demand.
- `scripts/install.sh`: one-command installer (`curl ... | bash`) that installs
  packages, downloads the official binary, installs the launcher and sets PATH.
- `scripts/uninstall.sh`: draft uninstaller.
- `README.md`: architecture, verified status, install steps, operations,
  limitations and release plan.
- `docs/RESEARCH.md`: packaging research, options matrix and sources.

### Verified

- OpenCode v2.5.1 starts in Termux (`opencode --version`).
- Local server and API: `api get /api/info` returns `persistentPty: true`.
- `mcp list` works.
- TUI renders under a PTY (logo, prompt, model picker, version).
- PTY helper reports `0.6.0 (protocol 9)`.
- No proot and no Linux distribution involved.

### Known limitations

- Not an officially supported platform.
- The built-in `opencode service ...` commands are replaced by the launcher.
- Provider login, model prompts, tool calls, subagents and LSP still need
  interactive testing.
- File watching is disabled by default.
- Soft keyboard cannot send `shift+tab`; remap the agent-cycle key.
