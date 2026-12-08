# Sapheron WebRTC builds

Our own builds of Google's open-source [WebRTC](https://webrtc.googlesource.com/src)
for the Sapheron App Kit (Android and iOS). Each build follows Chrome's current
stable WebRTC branch and is audio-only.

| Platform | Output | How |
|---|---|---|
| Android | `libwebrtc.aar` (armeabi-v7a, arm64-v8a, x86_64, x86) | `scripts/build-android.sh` on x86_64 Ubuntu 24.04 |
| iOS | `WebRTC.xcframework` (device arm64, simulator arm64 + x86_64) | GitHub Actions on macOS |

Build settings: release, no tests or examples, no H.264 / proprietary codecs,
no protobuf, `symbol_level=1`.

Every release names the exact WebRTC branch and commit in `BUILD-INFO.txt` and
carries a SHA-256 checksum for each file.

## Licence

WebRTC is © The WebRTC project authors, under the BSD 3-Clause licence
(`LICENSE-webrtc`) with an additional patent grant (`PATENTS-webrtc`). The
binaries here are that code, compiled. They also include third-party code that
WebRTC itself bundles, under those projects' own licences. The build scripts
in this repository are under the same BSD 3-Clause terms.
