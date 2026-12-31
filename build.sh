#!/bin/sh
# Builds "build/Blood Editor.app". Needs Blood 0.0.28, Rust and Xcode's command line tools (macOS 26 or
# later); docs/BUILDING.md says how to get them. The first build downloads Blood's interface packages and
# TinyASR's speech model, 34 MB; see native/tinyasr/WHERE.md.
set -e
cd "$(dirname "$0")"
PATH="$HOME/.blood/bin:$PATH"
# The Blood this is written for, also when a newer one is the default.
export BLOOD_TOOLCHAIN="${BLOOD_TOOLCHAIN:-0.0.28}"
app="build/Blood Editor.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources" build/tmp

# TinyASR's model for English, Spanish, Italian and Portuguese, and its voice detector.
tiny_from="https://raw.githubusercontent.com/dkaraush/tinyasr/c2e03f26442ab2e4b9e14c3919a85eede2f86d84/models"
model() {
    if [ -f "build/models/$2" ]; then return; fi
    mkdir -p build/models
    curl -fL --retry 3 --progress-bar "$tiny_from/$1" -o "build/models/$2.gz"
    if ! echo "$3  build/models/$2.gz" | shasum -a 256 -c - > /dev/null; then rm "build/models/$2.gz"; echo "$1 isn't the file it should be." >&2; exit 1; fi
    gunzip "build/models/$2.gz"
}
model en-es-it-pt.tzf.gz speech.tzf 7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20
model silero_vad.onnx.gz voice.onnx 4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13

# Downloads only what isn't on this Mac yet.
blood pkg fetch > /dev/null

# The app and its helpers don't depend on each other.
blood build bloodeditor.main -o build/tmp/bloodeditor & blood_pid=$!
tiny_lib=build/tmp/tinyasr/release/libtinyasr.a
if [ ! -f $tiny_lib ]; then cargo build --release --features c-api --manifest-path native/tinyasr/Cargo.toml --target-dir build/tmp/tinyasr; fi
helper() {
    if [ build/tmp/$1 -nt native/tiny.swift ] && [ build/tmp/$1 -nt $2 ] && [ build/tmp/$1 -nt $tiny_lib ]; then return; fi
    swiftc -parse-as-library -O -target arm64-apple-macos26.0 -suppress-warnings -import-objc-header native/tinyasr/include/tinyasr.h native/tiny.swift $2 $tiny_lib -Xlinker -dead_strip -o build/tmp/$1
}
helper be-transcribe native/transcribe.swift & hear_pid=$!
helper be-record native/record.swift
wait $hear_pid
wait $blood_pid
# New files rather than new contents, so a copy that is open keeps running.
rm -f "$app/MacOS/bloodeditor" "$app/MacOS/be-transcribe" "$app/MacOS/be-record"
cp build/tmp/bloodeditor build/tmp/be-transcribe build/tmp/be-record "$app/MacOS/"
cp native/Info.plist "$app/Info.plist"
cp build/models/speech.tzf build/models/voice.onnx "$app/Resources/"
cp native/Credits.html "$app/Resources/"
# The licences of everything that ships inside the app.
rm -rf "$app/Resources/Licenses" "$app/Resources/TinyASR License.txt"
mkdir -p "$app/Resources/Licenses"
cp LICENSE "$app/Resources/Licenses/Blood Editor.txt"
cp native/licenses/*.txt "$app/Resources/Licenses/"
cp native/tinyasr/LICENSE "$app/Resources/Licenses/TinyASR.txt"
tools="$HOME/.blood/toolchains/v$BLOOD_TOOLCHAIN"
if [ ! -d "$tools" ]; then tools="$(dirname "$(readlink -f "$(command -v blood)")")"; fi
cp "$tools/LICENSE" "$app/Resources/Licenses/Blood.txt"
cp "$tools/THIRD-PARTY-NOTICES.md" "$app/Resources/Licenses/Blood third-party notices.md"
cp "$tools/UNICODE-LICENSE.txt" "$app/Resources/Licenses/Unicode.txt"
if [ -f native/AppIcon.icns ]; then cp native/AppIcon.icns "$app/Resources/"; fi
codesign --force --sign - "$app/MacOS/be-transcribe"
codesign --force --sign - "$app/MacOS/be-record"
codesign --force --sign - "build/Blood Editor.app"
echo "Built build/Blood Editor.app"
