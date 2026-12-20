#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# WP-E: generates the mic-check loudness fixtures (Tests/Fixtures/audio) and
# prints ffmpeg's ebur128 integrated loudness and sample peak for each. The
# numbers it printed on 2026-10-10 (ffmpeg 9.0.1) are hardcoded in
# Tests/LuskoCameraMicAudioTests.swift; re-running regenerates identical audio.
#
#   ./Tools/lusko-wpe-audio-fixtures.sh Tests/Fixtures/audio
set -euo pipefail
OUT="${1:-Tests/Fixtures/audio}"
mkdir -p "$OUT"
ffmpeg -hide_banner -loglevel error -y -f lavfi \
  -i "aevalsrc='(0.30*sin(2*PI*180*t)+0.15*sin(2*PI*620*t)+0.08*sin(2*PI*2400*t))*(0.55+0.45*sin(2*PI*4*t))*gt(sin(2*PI*0.9*t)\,-0.2)+0.002*sin(2*PI*50*t)':s=48000:d=4" \
  -ac 1 -c:a pcm_s16le "$OUT/speechlike-48k.wav"
ffmpeg -hide_banner -loglevel error -y -f lavfi \
  -i "aevalsrc='0.2*sin(2*PI*100*t)*lt(t\,1)+0.05*sin(2*PI*1000*t)*gte(t\,1)*lt(t\,2)+0.12*sin(2*PI*6000*t)*gte(t\,2)':s=44100:d=3" \
  -ac 1 -c:a pcm_s16le "$OUT/tones-44k.wav"
ls -la "$OUT"
for f in "$OUT"/*.wav; do
  echo "== $f"
  ffmpeg -hide_banner -nostats -i "$f" -af ebur128=peak=sample -f null - 2>&1 | grep -A14 Summary | grep -E "I:|Peak:"
done
