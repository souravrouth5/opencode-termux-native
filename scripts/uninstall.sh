#!/data/data/com.termux/files/usr/bin/bash
# DRAFT uninstaller for OpenCode Native on Termux.
# Removes the launcher, PTY wrapper, binary and PATH entry.
# Keeps config/state unless --purge is passed.
set -euo pipefail

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME="${HOME:-/data/data/com.termux/files/home}"

echo "==> Stopping native server"
for pid in $(ps -eo pid,args | awk '/[o]pencode\.orig serve/ {print $1}'); do
  kill "$pid" 2>/dev/null || true
done

echo "==> Removing launcher files"
rm -f "$HOME/.opencode/bin/opencode" \
      "$HOME/.opencode/bin/opencode-pty" \
      "$HOME/.opencode/bin/opencode.orig"

if [ -f "$HOME/.bashrc" ]; then
  sed -i '/OpenCode (Termux native via glibc-runner)/d; /opencode\/bin/d' "$HOME/.bashrc"
fi

if [ "${1:-}" = "--purge" ]; then
  echo "==> Purging config and state"
  rm -rf "$HOME/.config/opencode" \
         "$HOME/.local/share/opencode" \
         "$HOME/.local/state/opencode" \
         "$HOME/.cache/opencode"
fi

echo
echo "==> Done. Termux packages (glibc-runner, ripgrep, git, patchelf) were left installed."
echo "    Remove them with: pkg uninstall glibc-runner ripgrep git patchelf"
