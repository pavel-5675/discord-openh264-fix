#!/usr/bin/env bash
# Online integration test: use the real Discord pin and let the script fetch
# the library through the real network path (direct -> Wayback Machine).
#
# Usage: tests/integration-wayback.sh [/path/to/app.asar]
#
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
SCRIPT="$ROOT/discord-openh264-fix"

if (($# >= 1)); then
  REAL_ASAR=$1
else
  REAL_ASAR=$(printf '%s\n' "$HOME"/.config/discord/app-*/resources/app.asar | sort -V | tail -n1)
  if [[ ! -f $REAL_ASAR ]]; then
    REAL_ASAR=/usr/share/discord/resources/app.asar
  fi
fi

if [[ -z $REAL_ASAR || ! -f $REAL_ASAR ]]; then
  echo "error: Discord app.asar not found; pass it as an argument" >&2
  exit 1
fi

PIN=$(grep -aoE 'OPENH264_PIN=Object\.freeze\(\{[^}]*\}' -- "$REAL_ASAR" | head -n1)
if [[ -z $PIN ]]; then
  echo "error: OPENH264_PIN not found in $REAL_ASAR" >&2
  exit 1
fi

SHA=$(sed -nE 's/.*[,{]sha256:"([^"]*)".*/\1/p' <<<"$PIN")
FILENAME=$(sed -nE 's/.*[,{]filename:"([^"]*)".*/\1/p' <<<"$PIN")

WORK=$(mktemp -d "${TMPDIR:-/tmp}/openh264-wayback.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

HOME_DIR="$WORK/home"
mkdir -p -- "$HOME_DIR/.config/discord/app-1.0.172/resources"
printf '%s\n' "$PIN" >"$HOME_DIR/.config/discord/app-1.0.172/resources/app.asar"

CACHE="$HOME_DIR/.config/discord/discord_asset_cache/openh264"

echo "Testing with the real pin from: $REAL_ASAR"
HOME="$HOME_DIR" \
  XDG_CONFIG_HOME="$HOME_DIR/.config" \
  XDG_DATA_HOME="$HOME_DIR/.local/share" \
  "$SCRIPT" --config-dir "$HOME_DIR/.config/discord"

GOT=$(sha256sum -- "$CACHE/$FILENAME" | cut -d' ' -f1)
if [[ $GOT == "$SHA" ]]; then
  echo "ok   downloaded $FILENAME through the real network path"
else
  echo "FAIL sha256 mismatch: got $GOT, expected $SHA" >&2
  exit 1
fi
