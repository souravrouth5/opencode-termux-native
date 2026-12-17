#!/data/data/com.termux/files/usr/bin/bash
# OpenCode Native on Termux - one-command installer.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/souravrouth5/opencode-termux-native/main/scripts/install.sh | bash
# or from a checkout:
#   ./scripts/install.sh
set -euo pipefail

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME="${HOME:-/data/data/com.termux/files/home}"
BIN_DIR="$HOME/.opencode/bin"

if [ ! -x "$PREFIX/bin/pkg" ]; then
  echo "error: this installer must run inside Termux (pkg not found)" >&2
  exit 1
fi
if [ "$(id -u)" = "0" ]; then
  echo "error: do not run as root; run as the Termux app user" >&2
  exit 1
fi

echo "==> Installing Termux packages"
pkg update || true
pkg install -y glibc-repo
pkg install -y glibc-runner ripgrep git patchelf curl

mkdir -p "$BIN_DIR"

if [ ! -x "$BIN_DIR/opencode.orig" ]; then
  echo "==> Downloading the official OpenCode binary (linux-arm64)"
  curl -fsSL https://opencode.ai/v2/install | bash -s -- --no-modify-path
  if [ -x "$BIN_DIR/opencode" ]; then
    mv "$BIN_DIR/opencode" "$BIN_DIR/opencode.orig"
  fi
fi
if [ ! -x "$BIN_DIR/opencode.orig" ]; then
  echo "error: OpenCode binary was not installed" >&2
  exit 1
fi

echo "==> Installing launcher and PTY wrapper"
cat > "$HOME/.opencode/bin/opencode" <<'OPENCODE_LAUNCHER'
#!/data/data/com.termux/files/usr/bin/bash
# OpenCode native launcher for Termux.
#
# The official OpenCode binary is a glibc-linked Bun executable. Termux is
# bionic, so it runs through Termux's glibc loader (glibc-runner). The v2 CLI
# starts a background server by re-executing itself; under ld.so that fails
# because /proc/self/exe points at the loader. This launcher starts the server
# itself and connects the CLI/TUI to it with --server.
set -u

# Termux's bionic preload (termux-exec) and bionic library paths must not leak
# into the glibc process; otherwise ld.so tries to load glibc's libc.so linker
# script and fails with "invalid ELF header".
unset LD_PRELOAD LD_LIBRARY_PATH

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME="${HOME:-/data/data/com.termux/files/home}"
GLIBC_PREFIX="$PREFIX/glibc"
# Pick the loader for this CPU (aarch64: ld-linux-aarch64.so.1, x86_64: ld-linux-x86-64.so.2, ...)
LD_SO="$(ls "$GLIBC_PREFIX"/lib/ld-linux-*.so.* 2>/dev/null | head -n 1)"
OPENCODE_BIN="$HOME/.opencode/bin/opencode.orig"
STATE_DIR="$HOME/.local/state/opencode"
SERVER_LOG="$STATE_DIR/native-server.log"
ENV_FILE="$HOME/.config/opencode/native-server.env"
PORT="${OPENCODE_NATIVE_PORT:-4097}"

if [ ! -x "$OPENCODE_BIN" ]; then
  echo "opencode: binary not found: $OPENCODE_BIN" >&2
  exit 1
fi
if [ ! -x "$LD_SO" ]; then
  echo "opencode: Termux glibc loader not found: $LD_SO (install glibc-runner)" >&2
  exit 1
fi

mkdir -p "$STATE_DIR" "$(dirname "$ENV_FILE")"

gen_password() {
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import secrets; print(secrets.token_hex(24))'
  elif command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 24
  else
    head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n'
  fi
}

# Persistent password for the local-only server.
if [ ! -s "$ENV_FILE" ] || ! grep -q 'OPENCODE_SERVER_PASSWORD=..' "$ENV_FILE"; then
  umask 077
  printf 'OPENCODE_SERVER_PASSWORD=%s\n' "$(gen_password)" >"$ENV_FILE"
fi
# shellcheck disable=SC1090
. "$ENV_FILE"
export OPENCODE_SERVER_PASSWORD

# Native (bionic) helpers, so child tools do not try to load glibc libraries.
[ -x "$PREFIX/bin/rg" ] && export OPENCODE_RIPGREP_PATH="$PREFIX/bin/rg"

# The PTY helper is a versioned glibc executable downloaded by OpenCode; the
# wrapper patches the newest one on demand before executing it.
[ -x "$HOME/.opencode/bin/opencode-pty" ] && export OPENCODE_PTY_BIN="$HOME/.opencode/bin/opencode-pty"
export OPENCODE_DISABLE_FILEWATCHER="${OPENCODE_DISABLE_FILEWATCHER:-1}"
export OPENCODE_DISABLE_AUTOUPDATE="${OPENCODE_DISABLE_AUTOUPDATE:-1}"

server_up() {
  "$PREFIX/bin/curl" -s -m 1 -o /dev/null "http://127.0.0.1:$PORT/api/info"
}

if ! server_up; then
  nohup "$LD_SO" "$OPENCODE_BIN" serve --hostname 127.0.0.1 --port "$PORT" >>"$SERVER_LOG" 2>&1 &
  for _ in $(seq 1 50); do
    server_up && break
    sleep 0.2
  done
fi

exec "$LD_SO" "$OPENCODE_BIN" --server "http://127.0.0.1:$PORT" "$@"
OPENCODE_LAUNCHER
chmod +x "$HOME/.opencode/bin/opencode"

cat > "$HOME/.opencode/bin/opencode-pty" <<'OPENCODE_PTY'
#!/data/data/com.termux/files/usr/bin/bash
# Stable PTY-helper entry point for native OpenCode on Termux.
# OpenCode downloads versioned glibc PTY helpers; patch the newest one on demand
# so it can be exec'd directly, then hand over to it.
set -u

unset LD_PRELOAD LD_LIBRARY_PATH

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME="${HOME:-/data/data/com.termux/files/home}"
GLIBC_PREFIX="$PREFIX/glibc"
LD_SO="$(ls "$GLIBC_PREFIX"/lib/ld-linux-*.so.* 2>/dev/null | head -n 1)"

HELPER="$(ls -dt "$HOME"/.cache/opencode/bin/opencode-pty/*/opencode-pty 2>/dev/null | head -n 1)"
if [ -z "$HELPER" ] || [ ! -x "$HELPER" ]; then
  echo "opencode-pty: helper not found under $HOME/.cache/opencode/bin/opencode-pty" >&2
  exit 1
fi

if [ ! -f "$HELPER.termux-patched" ] && [ -x "$PREFIX/bin/patchelf" ]; then
  if "$PREFIX/bin/patchelf" --set-interpreter "$LD_SO" --set-rpath "$GLIBC_PREFIX/lib" "$HELPER"; then
    touch "$HELPER.termux-patched"
  fi
fi

exec "$HELPER" "$@"
OPENCODE_PTY
chmod +x "$HOME/.opencode/bin/opencode-pty"

if ! grep -q 'OpenCode (Termux native via glibc-runner)' "$HOME/.bashrc" 2>/dev/null; then
  {
    echo
    echo '# OpenCode (Termux native via glibc-runner)'
    echo 'export PATH="$HOME/.opencode/bin:$PATH"'
  } >>"$HOME/.bashrc"
fi

echo
echo "==> Done."
echo "    Restart your shell (or: export PATH=\"\$HOME/.opencode/bin:\$PATH\")"
echo "    Then run: opencode"
