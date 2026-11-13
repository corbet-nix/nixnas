#!/usr/bin/env bash
# The file of a nixnas release, made by the release run (`ccid release build`): the static musl
# build of the TUI, as the flake's own `tui-musl` package (substituted toolchain, one derivation
# built). The release asset is that binary under its release name.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
: "${CCID_RELEASE_DIR:?run by ccid release build}"
: "${CCID_RELEASE_VERSION:?run by ccid release build}"
out=$(nix build --no-link --print-out-paths .#tui-musl -L)
binary="$out/bin/nixnas"
test -x "$binary"
if ldd "$binary" 2>&1 | grep -q 'not a dynamic executable\|statically linked'; then :; else
  echo "the release binary is not static" >&2; exit 1
fi
install -m755 "$binary" "$CCID_RELEASE_DIR/nixnas-tui-v$CCID_RELEASE_VERSION-x86_64-linux"
