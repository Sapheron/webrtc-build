#!/usr/bin/env bash
# Builds our own libwebrtc AAR for the Sapheron Android kit (com.sapheron:chat-calls).
#
# Runs on a throwaway x86_64 Ubuntu 24.04 machine (Google's Android build needs a
# Linux host). Usage, as a normal user with sudo:
#   WEBRTC_BRANCH=8154 bash build-android.sh
# WEBRTC_BRANCH is the WebRTC branch of Chrome's current stable milestone
# (https://chromiumdash.appspot.com/fetch_milestones, "webrtc_branch").
#
# Output in ~/out: libwebrtc.aar, libwebrtc.aar.sha256, BUILD-INFO.txt (branch,
# exact commit, gn args, date) so every kit release names the WebRTC it ships.
set -euo pipefail

: "${WEBRTC_BRANCH:?set WEBRTC_BRANCH, e.g. 8154}"
ARCHS="${ARCHS:-armeabi-v7a arm64-v8a x86_64 x86}"
# Audio-only calls: no tests/examples, release build, no H.264 (patents, size).
GN_ARGS='is_debug=false rtc_include_tests=false rtc_build_examples=false rtc_build_tools=false rtc_use_h264=false proprietary_codecs=false rtc_enable_protobuf=false symbol_level=1'

W="$HOME/webrtc"
OUT="$HOME/out"
mkdir -p "$W" "$OUT"
echo $$ > "$HOME/build.pid"
trap 'rm -f "$HOME/build.pid"' EXIT

sudo apt-get update -y
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y git curl python3 python3-pip lsb-release xz-utils file

if [ ! -d "$HOME/depot_tools" ]; then
  git clone --depth 1 https://chromium.googlesource.com/chromium/tools/depot_tools.git "$HOME/depot_tools"
fi
export PATH="$HOME/depot_tools:$PATH"
# First run sets depot_tools up (its own Python and tools); later runs reuse it.
gclient --version

cd "$W"
if [ ! -d src ]; then
  fetch --nohooks webrtc_android
fi
cd src
git fetch origin "refs/branch-heads/$WEBRTC_BRANCH:refs/remotes/branch-heads/$WEBRTC_BRANCH"
git checkout -f "branch-heads/$WEBRTC_BRANCH"
gclient sync -D --force --reset --with_branch_heads --with_tags

./build/install-build-deps.sh --android --no-prompt --no-chromeos-fonts

# shellcheck disable=SC2086
python3 tools_webrtc/android/build_aar.py \
  --build-dir out/aar \
  --output "$OUT/libwebrtc.aar" \
  --arch $ARCHS \
  --extra-gn-args $GN_ARGS

(cd "$OUT" && sha256sum libwebrtc.aar > libwebrtc.aar.sha256)
{
  echo "WebRTC branch: branch-heads/$WEBRTC_BRANCH"
  echo "Commit: $(git rev-parse HEAD)"
  echo "Commit date: $(git log -1 --format=%cI)"
  echo "Archs: $ARCHS"
  echo "GN args: $GN_ARGS"
  echo "Built: $(date -u +%FT%TZ) on $(lsb_release -ds) $(uname -m)"
  echo "AAR sha256: $(cut -d' ' -f1 "$OUT/libwebrtc.aar.sha256")"
} > "$OUT/BUILD-INFO.txt"
cat "$OUT/BUILD-INFO.txt"
ls -la "$OUT"
