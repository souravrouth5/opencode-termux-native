# OpenCode Native on Termux

Run the **official OpenCode CLI/TUI natively in Termux** on Android/arm64 — no
proot, no Linux distribution, no root.

This repository documents a working proof of concept and the launcher that
makes it work. It is **not** an official OpenCode or Termux project.

- **Status:** experimental, working proof of concept
- **OpenCode:** v2.5.1
- **Termux:** 0.119.0-beta.3 (GitHub APK)
- **Android:** 15 (SDK 35), arm64-v8a
- **Verified:** CLI starts, TUI renders, local server + API works, MCP listing works

---

## TL;DR

OpenCode ships as a **Bun-compiled, dynamically linked glibc binary** for
`linux-arm64`. Termux uses Android's **bionic** libc, so the binary cannot run
as-is. Termux's `glibc-runner` packages provide a glibc loader, which can run it.

One catch remains: the OpenCode v2 CLI starts a background server by
**re-executing itself** (`serve --service`). Under `ld.so`, `/proc/self/exe`
points at the loader instead of the app binary, so that re-exec fails. The
launcher in this repo avoids the re-exec entirely:

1. Start `opencode serve` ourselves through the Termux glibc loader.
2. Connect the CLI/TUI to it with `opencode --server http://127.0.0.1:4097`.

Result: the official binary, latest version, fully native, with the TUI and
server running on Termux.

---

## Architecture

```
Termux (bionic, Android arm64)
│
├── ~/.opencode/bin/opencode            # launcher (bash)
│   ├── ensures a local server is running
│   │     ld.so  opencode.orig serve --hostname 127.0.0.1 --port 4097
│   └── runs the client/TUI
│         ld.so  opencode.orig --server http://127.0.0.1:4097 "$@"
│
├── server process (glibc, via Termux ld.so)
│   ├── rg ................ Termux bionic ripgrep (OPENCODE_RIPGREP_PATH)
│   ├── opencode-pty ...... wrapper that patches + runs the glibc PTY helper
│   ├── shell / LSP ....... Termux bionic tools from $PATH
│   └── local API ......... 127.0.0.1:4097, password from a 0600 env file
│
└── $PREFIX/glibc ......... Termux glibc 2.44 (glibc-runner)
    └── lib/ld-linux-aarch64.so.1
```

Key principle: **the glibc process must not leak bionic state into its
children**, and bionic children must not inherit glibc library paths. The
launcher unsets `LD_PRELOAD`/`LD_LIBRARY_PATH`, and child tools are either
Termux-native or explicitly patched.

---

## Verified working

| Feature | Command / test | Result |
|---|---|---|
| CLI starts | `opencode --version` | ✅ `opencode v2.5.1` |
| Local server + API | `opencode api get /api/info` | ✅ returns version/pid/urls, `persistentPty: true` |
| MCP management | `opencode mcp list` | ✅ `No MCP servers configured` |
| TUI renders | `script -qec opencode /dev/null` under a PTY | ✅ logo, prompt, model picker, `2.5.1` |
| PTY helper | `opencode-pty --version` | ✅ `0.6.0 (protocol 9)` |
| No proot / no distro | process tree | ✅ runs directly on Termux bionic |

## Not yet verified

These need a human at the terminal and/or provider credentials:

- Provider login and an actual model response
- Tool execution (bash, read, edit, grep, glob)
- Subagents
- LSP servers
- Clipboard/paste and soft-keyboard behavior
- Session persistence across a server restart
- Updates of `opencode.orig` while the server is running

---

## Environment tested

| Component | Version |
|---|---|
| Termux | 0.119.0-beta.3, GitHub APK, Android 15 (SDK 35), arm64-v8a |
| Termux glibc | 2.44 |
| glibc-runner | 2.0-3 |
| ripgrep (Termux) | 16.0.0 |
| git (Termux) | 2.56.1-2 |
| OpenCode | v2.5.1, Bun standalone, 267,832,312 bytes |
| OpenCode PTY helper | 0.6.0 (`0.6.0-7a0f3fa51d79d068`) |
| Dev container used while building this | proot Ubuntu 26.04.1 LTS, glibc 2.43 |

---

## Install (one command)

Inside Termux (use the F-Droid or GitHub build):

```bash
curl -fsSL https://raw.githubusercontent.com/souravrouth5/opencode-termux-native/main/scripts/install.sh | bash
```

That single command:

1. installs `glibc-runner`, `ripgrep`, `git`, `patchelf`, `curl` and the Termux glibc repository,
2. downloads the official OpenCode `linux-arm64` binary,
3. installs the `opencode` launcher and `opencode-pty` wrapper into `~/.opencode/bin`,
4. adds `~/.opencode/bin` to `PATH` in `~/.bashrc`.

Then run:

```bash
opencode
```

The first run creates `~/.config/opencode/native-server.env` (mode 0600) with a
random local-server password and starts the local server in the background.

> From a checkout you can run `./scripts/install.sh` instead.

<details>
<summary>Manual install (what the script does)</summary>

### 1. Termux packages

```bash
pkg update
pkg install glibc-repo
pkg install glibc-runner ripgrep git patchelf curl
```

### 2. Get the official OpenCode binary

```bash
mkdir -p ~/.opencode/bin
curl -fsSL https://opencode.ai/v2/install | bash -s -- --no-modify-path
mv ~/.opencode/bin/opencode ~/.opencode/bin/opencode.orig
```

The installer selects the glibc `linux-arm64` build on Termux. If you already
have OpenCode in a proot distro, you can copy that binary instead.

### 3. Install the launcher and PTY wrapper

```bash
cp scripts/opencode scripts/opencode-pty ~/.opencode/bin/
chmod +x ~/.opencode/bin/opencode ~/.opencode/bin/opencode-pty
echo 'export PATH="$HOME/.opencode/bin:$PATH"' >> ~/.bashrc
```

### 4. Run

```bash
opencode
```

</details>

---

## Usage and operations

```bash
# TUI / CLI (all arguments are passed through)
opencode
opencode run "explain this repo"

# server log
tail -f ~/.local/state/opencode/native-server.log

# stop the native server
ps -eo pid,args | awk '/[o]pencode\.orig serve/ {print $1}' | xargs -r kill

# use a different port
OPENCODE_NATIVE_PORT=4098 opencode
```

Environment used by the launcher:

| Variable | Meaning |
|---|---|
| `OPENCODE_NATIVE_PORT` | Local server port (default `4097`) |
| `OPENCODE_RIPGREP_PATH` | Set to Termux's bionic `rg` |
| `OPENCODE_PTY_BIN` | Set to the PTY wrapper |
| `OPENCODE_DISABLE_FILEWATCHER` | Defaults to `1` (inotify is unreliable on Android) |
| `OPENCODE_DISABLE_AUTOUPDATE` | Defaults to `1` (updates are managed by you) |
| `OPENCODE_SERVER_PASSWORD` | Read from `native-server.env` |

---

## Known issues and limitations

- **Unofficial.** No Android/Termux target exists in OpenCode's npm packages or
  release artifacts. This is community glue around the official glibc binary.
- **The normal `opencode service ...` commands do not work.** The launcher's
  server replaces the background service. Use the operations above.
- **Two libcs in one machine, not one process.** Every child executable must be
  either bionic (Termux) or a patched glibc binary. Unpatched glibc children
  fail to exec because `/lib/ld-linux-aarch64.so.1` does not exist.
- **`patchelf` on the main OpenCode binary segfaults it.** Do not patch the Bun
  standalone binary; wrap it instead. (Only helper binaries are patched.)
- **Updates:** if `opencode.orig` changes while the server runs, stop the server
  and restart. The PTY wrapper re-patches new helper versions automatically.
- **File watching is disabled by default** because inotify/watcher support on
  Android is unreliable.
- **Soft keyboard:** Termux cannot send `shift+tab`, so the default
  agent-cycle binding is unreachable. Remap it in
  `~/.config/opencode/cli.json`, for example:
  ```json
  { "keybinds": { "agent.cycle": "tab", "agent.cycle.reverse": "shift+tab" } }
  ```
- **Clipboard:** OSC 52 works in Termux; under tmux, enable OSC 52 passthrough.
- **Security:** the server binds to `127.0.0.1` only and uses a random password
  stored in a 0600 file. Do not change it to `0.0.0.0`.

---

## How we got here (experiment log)

1. Started from an existing OpenCode v2.5.1 install inside proot Ubuntu 26.04.
2. Audited the Termux host: arm64, Android 15, Termux 0.119, no JS runtime, no
   glibc; Termux repo had `bun`, `nodejs`, `ripgrep`, `git`, `patchelf`.
3. Researched packaging: OpenCode ships Bun-compiled glibc/musl binaries for
   linux/macOS/Windows only; no Android target.
4. Installed `glibc-repo`, `glibc-runner`, `ripgrep`, `git` in Termux.
5. `grun opencode --version` → **works** (`v2.5.1`).
6. Any command needing the background server failed:
   `serve: error while loading shared libraries: serve: cannot open shared object file`.
7. `strace` showed the CLI re-execs
   `ld-linux-aarch64.so.1 ["...", "serve", "--service"]`
   because `/proc/self/exe` is the loader.
8. Tried and rejected:
   - `patchelf` on the main binary → **segfault** (Bun standalone payload).
   - `ld.so --argv0 opencode.orig ...` → execPath still comes from
     `/proc/self/exe`.
   - `serve` symlinks in the working directory and in `$PREFIX/glibc/lib` →
     `ld.so` does not accept a bare executable name.
9. Found the `--server <url>` global flag. Started a plain
   `opencode serve --port 4097` via `ld.so` and connected:
   `opencode --server http://127.0.0.1:4097 api get /api/info` → **works**.
10. Built the launcher around that, patched the glibc PTY helper with
    `patchelf`, pointed ripgrep at Termux's bionic `rg`, and scrubbed
    `LD_PRELOAD` (Termux's `termux-exec` preload otherwise breaks glibc).
11. Verified the TUI renders under a PTY: logo, prompt, model picker,
    `shift+tab agents`, version `2.5.1`.

---

## Repository layout

```
README.md                 this document
docs/RESEARCH.md          background research, options matrix, sources
CHANGELOG.md              release notes
scripts/opencode          the launcher (bash)
scripts/opencode-pty      PTY-helper wrapper (patches newest helper on demand)
scripts/install.sh        one-command installer (self-contained)
scripts/uninstall.sh      draft uninstaller
```

---

## Release plan

Planned `v0.1.0` release contents:

- `opencode` launcher
- `opencode-pty` wrapper
- Install/uninstall scripts
- This document (PDF/Markdown)

Checklist before tagging:

- [ ] Pick a license (recommend MIT) and add `LICENSE`
- [ ] Verify the official installer path on a clean Termux
- [ ] Test provider login + one model prompt
- [ ] Test a bash tool call, a subagent, and one LSP server
- [ ] Test clipboard and soft-keyboard behavior
- [ ] Add a screenshot/GIF of the TUI
- [ ] Decide whether the release ships only scripts or a `tar.gz`
- [ ] Tag `v0.1.0` and attach the archive

---

## Sources and credits

- OpenCode docs: <https://opencode.ai/docs/>
- Termux: <https://termux.dev>
- Termux glibc packages: <https://github.com/termux/glibc-packages>
- glibc-runner: <https://github.com/termux-pacman/glibc-packages>
- Community OpenCode-on-Termux projects (independent prior art):
  <https://github.com/Hope2333/opencode-termux>,
  <https://github.com/guysoft/opencode-termux>,
  <https://github.com/Thr45hx/opencode-termux-native>
- More detail and references in [`docs/RESEARCH.md`](docs/RESEARCH.md).

OpenCode is a project of its respective authors. Termux is a project of its
respective authors. This repository is unaffiliated glue and documentation.
