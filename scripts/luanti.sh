#!/usr/bin/env bash
# Play on the qatan Luanti server with voice chat, without installing
# anything: runs Mumble and the Luanti client with `nix run`.
#
#   ./scripts/luanti.sh
#
# Both come from this flake's pinned nixpkgs, so the client matches the
# server's Luanti version. In Mumble, connect to qatan.lan on port 64738 with
# the server password (see hosts/qatan/mumble.nix); Mumble remembers the
# server after the first time.
#
# Mumble is started in its own session and left running when Luanti exits
# (including on Ctrl-C). Quit it from its menu (Server -> Quit, Ctrl-Q): it
# has no clean way to be stopped from outside, and a signal makes it offer to
# restore its settings from a backup on the next start.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if pgrep -u "$(id -u)" -f '/bin/\.?mumble(-wrapped)?( |$)' >/dev/null; then
  echo "Mumble is already running."
else
  setsid nix run --inputs-from "$REPO" nixpkgs#mumble >/dev/null 2>&1 </dev/null &
fi

nix run --inputs-from "$REPO" nixpkgs#luanti-client
