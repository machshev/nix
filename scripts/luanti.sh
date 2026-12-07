#!/usr/bin/env bash
# Play on the qatan Luanti server with voice chat, without installing
# anything: runs Mumble and the Luanti client with `nix run`.
#
#   ./scripts/luanti.sh
#
# Both come from this flake's pinned nixpkgs, so the client matches the
# server's Luanti version. Mumble starts in the background and is closed
# again when Luanti exits. In Mumble, connect to qatan on port 64738 with the
# server password (see hosts/qatan/mumble.nix); Mumble remembers the server
# after the first time.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

nix run --inputs-from "$REPO" nixpkgs#mumble &
mumble_pid=$!
trap 'kill "$mumble_pid" 2>/dev/null || true' EXIT

nix run --inputs-from "$REPO" nixpkgs#luanti-client
