#!/bin/sh
# Builds "build/Blood Editor.app". Needs Blood 0.0.23 and Xcode's command line tools (macOS 26 or later).
set -e
cd "$(dirname "$0")"
PATH="$HOME/.blood/bin:$PATH"
app="build/Blood Editor.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources" build/tmp
# The two compilers don't depend on each other.
blood build bloodeditor.main -o build/tmp/bloodeditor & blood_pid=$!
if [ native/transcribe.swift -nt build/tmp/be-transcribe ]; then
    swiftc -parse-as-library -O -target arm64-apple-macos26.0 -suppress-warnings native/transcribe.swift -o build/tmp/be-transcribe
fi
wait $blood_pid
# New files rather than new contents, so a copy that is open keeps running.
rm -f "$app/MacOS/bloodeditor" "$app/MacOS/be-transcribe"
cp build/tmp/bloodeditor build/tmp/be-transcribe "$app/MacOS/"
cp native/Info.plist "$app/Info.plist"
if [ -f native/AppIcon.icns ]; then cp native/AppIcon.icns "$app/Resources/"; fi
codesign --force --sign - "$app/MacOS/be-transcribe"
codesign --force --sign - "build/Blood Editor.app"
echo "Built build/Blood Editor.app"
