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

# JNI fix. Upstream build_aar.py ships only placeholder JNI classes: the real
# <Class>Jni classes and the J.N natives class (jni_zero) are normally generated
# when an APP is built, so the stock AAR crashes with NoClassDefFoundError
# (org/webrtc/PeerConnectionFactoryJni) as soon as WebRTC starts. We make the
# .so's JNI registration cover every Java library in libwebrtc, then add the
# real classes to classes.jar below.
python3 - sdk/android/BUILD.gn <<'PY'
import re, sys
p = sys.argv[1]; s = open(p).read()
m = re.search(r'dist_jar\("libwebrtc"\) \{.*?deps = \[(.*?)\]', s, re.S)
deps = [d.strip() for d in m.group(1).split(',') if d.strip()]
old = 'java_targets = [ ":libjingle_peerconnection_metrics_default_java" ]'
assert old in s, "java_targets line not found; check sdk/android/BUILD.gn"
s = s.replace(old, 'java_targets = [ ' + ', '.join(deps) + ' ]\n    # Java classes whose native side is not linked (e.g. the AV1 encoder in an\n    # audio-only build) get stubs that throw if called, instead of failing the build.\n    add_stubs_for_missing_jni = true')
open(p, 'w').write(s)
print('JNI registration now covers', len(deps), 'Java targets')
PY

# shellcheck disable=SC2086
python3 tools_webrtc/android/build_aar.py \
  --build-dir out/aar \
  --output "$OUT/libwebrtc.aar" \
  --arch $ARCHS \
  --extra-gn-args $GN_ARGS

# Build the final JNI registration (J.N natives) on the first arch, compile it,
# and put it plus every real <Class>Jni class into the AAR's classes.jar.
FIRST_ARCH="${ARCHS%% *}"
O="out/aar/$FIRST_ARCH"
autoninja -C "$O" sdk/android:libjingle_peerconnection_so__jni_registration
SRCJAR="$O/gen/sdk/android/libjingle_peerconnection_so__jni_registration.srcjar"
[ -f "$SRCJAR" ] || { echo "missing $SRCJAR"; exit 1; }
JNI_TMP="$(mktemp -d)"
mkdir -p "$JNI_TMP/src" "$JNI_TMP/classes"
(cd "$JNI_TMP" && unzip -q -o "$OUT/libwebrtc.aar" classes.jar)
SRCJAR_ABS="$PWD/$SRCJAR"
(cd "$JNI_TMP/src" && unzip -q -o "$SRCJAR_ABS")
JAVAC="third_party/jdk/current/bin/javac"
find "$JNI_TMP/src" -name '*.java' > "$JNI_TMP/sources.txt"
"$JAVAC" --release 11 -nowarn -cp "$JNI_TMP/classes.jar" -d "$JNI_TMP/classes" @"$JNI_TMP/sources.txt"
python3 - "$OUT/libwebrtc.aar" "$JNI_TMP/classes" "$O" <<'PY'
import io, os, sys, zipfile, fnmatch
aar, compiled, outdir = sys.argv[1], sys.argv[2], sys.argv[3]
src = zipfile.ZipFile(aar)
cls = zipfile.ZipFile(io.BytesIO(src.read('classes.jar')))
entries = {n: cls.read(n) for n in cls.namelist()}
before = len(entries)
# Real <Class>Jni classes from every generated jni java library jar.
added_jni = 0
for root, _, files in os.walk(outdir):
    for f in files:
        if not f.endswith('.jar') or 'jni' not in f.lower():
            continue
        try:
            z = zipfile.ZipFile(os.path.join(root, f))
        except zipfile.BadZipFile:
            continue
        for n in z.namelist():
            base = n.rsplit('/', 1)[-1]
            if (fnmatch.fnmatch(base, '*Jni.class') or fnmatch.fnmatch(base, '*Jni$*.class')) and n not in entries:
                entries[n] = z.read(n); added_jni += 1
# Compiled final registration (J.N and friends).
added_final = 0
for root, _, files in os.walk(compiled):
    for f in files:
        full = os.path.join(root, f)
        n = os.path.relpath(full, compiled)
        entries[n] = open(full, 'rb').read(); added_final += 1
natives = sum(1 for n in entries if n.endswith('$Natives.class'))
jni = sum(1 for n in entries if n.rsplit('/', 1)[-1].endswith('Jni.class'))
has_jn = 'J/N.class' in entries
print(f'classes.jar: {before} -> {len(entries)}; +{added_jni} Jni, +{added_final} final; Natives={natives} Jni={jni} J/N={has_jn}')
assert jni >= natives, 'some $Natives interfaces have no Jni class'
assert has_jn, 'J/N.class missing'
buf = io.BytesIO()
with zipfile.ZipFile(buf, 'w', zipfile.ZIP_DEFLATED) as z:
    for n in sorted(entries):
        z.writestr(zipfile.ZipInfo(n, (1980, 1, 1, 0, 0, 0)), entries[n], zipfile.ZIP_DEFLATED)
newaar = aar + '.new'
with zipfile.ZipFile(newaar, 'w', zipfile.ZIP_DEFLATED) as z:
    for item in src.infolist():
        data = buf.getvalue() if item.filename == 'classes.jar' else src.read(item.filename)
        z.writestr(item, data)
os.replace(newaar, aar)
PY
rm -rf "$JNI_TMP"

(cd "$OUT" && sha256sum libwebrtc.aar > libwebrtc.aar.sha256)
{
  echo "WebRTC branch: branch-heads/$WEBRTC_BRANCH"
  echo "Commit: $(git rev-parse HEAD)"
  echo "Commit date: $(git log -1 --format=%cI)"
  echo "Archs: $ARCHS"
  echo "GN args: $GN_ARGS"
  echo "JNI: real <Class>Jni classes and J.N registration added to classes.jar (see script)"
  echo "Built: $(date -u +%FT%TZ) on $(lsb_release -ds) $(uname -m)"
  echo "AAR sha256: $(cut -d' ' -f1 "$OUT/libwebrtc.aar.sha256")"
} > "$OUT/BUILD-INFO.txt"
cat "$OUT/BUILD-INFO.txt"
ls -la "$OUT"
