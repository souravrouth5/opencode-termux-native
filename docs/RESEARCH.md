# Research notes: running OpenCode natively on Termux

These notes record the investigation behind the launcher. They were gathered in
December 2026 from the OpenCode docs, npm/GitHub metadata, Termux package
indexes, and community projects. Facts marked **verified locally** were tested
on the device described in the README; the rest come from upstream sources and
are cited at the end.

## 1. The question

Can the **latest official OpenCode** run in **Termux** on Android/arm64 with the
same functionality as on desktop Linux (TUI, tools, subagents, LSP), without
proot or a Linux distribution?

## 2. How OpenCode is distributed

As of v2.5.1 (December 2026):

- The project lives at `github.com/anomalyco/opencode` (default branch `dev`).
- Current CLI package: **`@opencode/cli` v2.5.1**. Legacy V1: `opencode-ai`.
- Install channels: curl installer, npm/bun/pnpm/yarn, Homebrew, Arch/AUR,
  mise, Nix, Docker, and standalone GitHub release archives.
- The npm "app" package is a **tiny launcher**: a `bin` stub plus
  `postinstall.mjs`. The real application is a per-platform package, e.g.
  `@opencode/cli-linux-arm64` (267,832,312 bytes for v2.5.1).
- Platform matrix: `darwin | linux | win32` × `arm64 | x64`, with `-musl` and
  `-baseline` (x64) variants. **There is no `android` target and no Termux
  asset.**
- The shipped CLI is a **Bun-compiled, self-contained executable** embedding
  JavaScriptCore and the app bundle (`/$bunfs/root/...`).
- The Linux arm64 build is **dynamically linked against glibc**
  (`ld-linux-aarch64.so.1`), with a separate **musl** build for Alpine-style
  systems.

**Consequence:** there is no "run it as JavaScript under Node/Bun" path. The npm
package contains no JS entry point for the app; it only copies a native
executable. Any native solution must run the compiled binary (or rebuild it).

## 3. Why Termux is different

Termux is not a normal Linux userland:

- libc is Android **bionic**, not glibc or musl.
- The dynamic linker is `/system/bin/linker64`.
- There is no `/lib` or `/usr` in the root filesystem; everything lives under
  `$PREFIX` (`/data/data/com.termux/files/usr`).
- `$PREFIX/bin/bash` is a bionic PIE with interpreter `/system/bin/linker64`
  (**verified locally** with `readelf`).
- Termux has a `termux-exec` preload (`LD_PRELOAD`) that rewrites `/usr/bin/env`
  shebangs; it is bionic-only and must not leak into a glibc process
  (**verified locally**: it causes `libc.so: invalid ELF header`).

A glibc binary's interpreter is an absolute path (`/lib/ld-linux-aarch64.so.1`),
which does not exist in Termux. This is the core incompatibility.

## 4. Options considered

Ranked by "keeps the full OpenCode experience working", then maintenance effort.

| # | Approach | Full features | Effort | Verdict |
|---|---|---|---|---|
| 1 | Third-party bionic OpenCode builds (Hope2333, guysoft, bd-loser, Lucas7X7) | best claim | low | Fallback / alternative, but third-party binaries and version lag |
| 2 | glibc via `patchelf` + DNS shim (Thr45hx) | TUI works, child tools fragile | low | Rejected: patching the Bun binary segfaults it (**verified locally**) |
| 3 | `glibc-runner` + official binary | TUI works; server needs workaround | low | **Chosen**, with a launcher that starts the server explicitly |
| 4 | proot-distro Debian | everything | medium | Works, but not native and slower (the starting point) |
| 5 | Android Bun build + build OpenCode from source | unknown | high | Not needed; no JS entry point is published |
| 6 | Userland-exec + shims (tribixbite, Happ1ness) | shim-dependent | high | Prior art for Bun on bionic; unnecessary here |
| 7 | `gcompat` | unlikely | low | Not viable for Bun/JavaScriptCore |

### Why glibc-runner

- It runs the **official upstream binary**, so the version stays current.
- It is near-native: no ptrace, no syscall emulation.
- Termux's glibc packages are built with their own prefix, so **glibc child
  binaries exec directly** (their interpreter is
  `$PREFIX/glibc/lib/ld-linux-aarch64.so.1`, **verified locally**).
- The main binary still has `/lib/ld-linux-aarch64.so.1`, so it must be started
  through `ld.so`.

### glibc-runner mechanics

`grun` is a bash script (`$PREFIX/opt/glibc-runner/glibc-runner.sh`):

- `grun ./binary` → `exec ld.so ./binary`.
- It unsets `LD_PRELOAD` and prepends `$PREFIX/glibc/bin` to `PATH`.
- `grun -c ./binary` patches interpreter + RPATH with `patchelf`.
- `grun -s` starts a glibc bash; `grun -t` enables the glibc `termux-exec`.
- It does **not** set `LD_LIBRARY_PATH` by default (only with `--findlib`).

Known caveats (confirmed by research and locally):

- `/proc/self/exe` points at `ld.so` under `grun`. This breaks self-reexec and
  self-update logic.
- `LD_PRELOAD` poisoning from bionic tools.
- DNS depends on glibc finding `resolv.conf`. The Termux package sets up
  `$PREFIX/glibc/etc/resolv.conf` → `$PREFIX/etc/resolv.conf` (**verified
  locally**), so DNS is expected to work.
- Seccomp traps (`openat2`, `fchmodat2`, `close_range`) can still affect glibc
  programs on Android.

## 5. The v2 server problem

OpenCode v2 has a background-service architecture. When the CLI needs a server
it re-executes itself as `serve --service` (**verified locally** with `strace`):

```
execve("$PREFIX/glibc/lib/ld-linux-aarch64.so.1",
       [".../ld-linux-aarch64.so.1", "serve", "--service"], ...)
```

Because the process was started as `ld.so opencode`, `/proc/self/exe` is
`ld.so`. `ld.so` then treats `serve` as the program to load and fails:

```
serve: error while loading shared libraries: serve: cannot open shared object file
```

Attempts to fix this:

| Attempt | Result |
|---|---|
| `patchelf --set-interpreter/--set-rpath` on `opencode` | **Segfault** (Bun standalone payload is not patchelf-safe) |
| `ld.so --argv0 opencode.orig opencode.orig ...` | `execPath` still resolves from `/proc/self/exe` |
| `serve` symlink in CWD / in `$PREFIX/glibc/lib` | `ld.so` rejects a bare name with no slash |
| `--standalone` | Same re-exec, same failure |
| **Start `opencode serve` ourselves + `--server` flag** | **Works** |

The `--server <url>` global flag lets the CLI/TUI use an existing server instead
of spawning the background service. This is the basis of the launcher.

## 6. Helper tools

- **ripgrep:** OpenCode normally downloads its own glibc `rg`, and its
  platform detection fails on Android (`unsupported platform for ripgrep:
  arm64-android`, issue #69956). Termux's bionic `rg` works as a child of the
  glibc server as long as no glibc `LD_LIBRARY_PATH` leaks (**verified
  locally**). The launcher sets `OPENCODE_RIPGREP_PATH` to it.
- **PTY helper:** a versioned glibc executable
  (`~/.cache/opencode/bin/opencode-pty/<version>/opencode-pty`) with interpreter
  `/lib/ld-linux-aarch64.so.1`. `patchelf` safely patches this small helper
  (**verified locally**: it then reports `0.6.0 (protocol 9)`). The wrapper
  patches the newest version on demand.
- **File watcher:** `@parcel/watcher` bindings are often the wrong architecture
  on Android, and inotify behavior is unreliable. `OPENCODE_DISABLE_FILEWATCHER=1`
  is a documented workaround for Android/proot setups (issues #58503, #66654).

## 7. Community OpenCode-on-Termux reports

- **Working reports:** several independent native projects claim a fully
  working TUI on Termux (Hope2333, guysoft, Lucas7X7, bd-loser). Reddit users
  also report OpenCode v2 working under `glibc-runner`.
- **Common failures:**
  - OpenCode's installer downloads a glibc binary that cannot load.
  - Auto-downloaded `rg`, plugins, and self-updates are glibc and fail.
  - PTY-backed shells and fuzzy find can fail when embedded `.so` files remain
    glibc-linked.
  - Terminal watcher backend unsupported.
  - No `SIGWINCH` relayout with the soft keyboard; paste freezes.
  - Soft keyboard cannot send `shift+tab`.
- **Trust caveat:** most third-party projects are small, single-maintainer,
  self-reported efforts. Prefer the official binary plus auditable glue when
  possible, which is what this repo does.

## 8. Decision

Use **Termux glibc + the official OpenCode binary + a launcher that starts the
server explicitly**. This keeps the latest upstream version, requires no
third-party OpenCode binary, and avoids proot. Known gaps are documented in the
README rather than hidden.

## 9. Sources

- OpenCode docs: <https://opencode.ai/docs/> and
  <https://opencode.ai/docs/llms.txt>
- OpenCode repository: <https://github.com/anomalyco/opencode>
- npm registry metadata for `@opencode/cli`, `@opencode/cli-linux-arm64`,
  `opencode-ai`
- Termux: <https://termux.dev>, package index
  <https://packages.termux.dev/apt/termux-main/>
- Termux glibc packages: <https://github.com/termux/glibc-packages>
- glibc-runner wiki: <https://github.com/termux-pacman/glibc-packages/wiki>
- Bun Android status: <https://bun.com/blog/bun-v1.4>,
  <https://github.com/oven-sh/bun/issues/44918>
- Community OpenCode-on-Termux projects:
  <https://github.com/Hope2333/opencode-termux>,
  <https://github.com/guysoft/opencode-termux>,
  <https://github.com/Thr45hx/opencode-termux-native>,
  <https://github.com/Lucas7X7/opencode-termux-native>
- glibc-runner OpenCode recipe:
  <https://gist.github.com/autowert66/51a3856f975fed1064754a9abc38585e>
- Reddit report: <https://reddit.com/r/termux/comments/1wqs0dk/opencode_v2_is_really_faster_and_more_efficient>
