#!/bin/zsh
# Requires the optional macOS Milena speech voice and a configured local model.
set -euo pipefail
repo="${0:A:h:h}"
tmp="$(mktemp -d)"
trap 'rm -f "$tmp/sample.aiff" "$tmp/sample.wav" "$tmp/result"; rmdir "$tmp"' EXIT
say -v Milena -o "$tmp/sample.aiff" 'Доброе утро. Сегодня в нашем городе ярко светит солнце.'
afconvert -f WAVE -d LEI16@16000 -c 1 "$tmp/sample.aiff" "$tmp/sample.wav"
SUBTITRY_PORT="${SUBTITRY_PORT:-18973}" "$repo/dist/Subtitry.app/Contents/MacOS/Subtitry" --selftest "$tmp/sample.wav" | tee "$tmp/result"
grep -Ei 'доброе утро|светит солнце' "$tmp/result" >/dev/null
