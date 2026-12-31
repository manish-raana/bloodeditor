#!/bin/sh
# Makes the disk image to give to other people: "build/release/Blood Editor VERSION.dmg".
#
#   ./release.sh                                       a test image, signed for this Mac only
#   SIGN="Developer ID Application: …" ./release.sh    signed with your Apple certificate
#   SIGN="…" NOTARY=profile ./release.sh               also sent to Apple to be notarized
#
# Other Macs open the app without a warning only after the last one. NOTARY is the name of a sign-in
# saved once with: xcrun notarytool store-credentials
set -e
cd "$(dirname "$0")"
sign="${SIGN:--}"
if [ -n "$NOTARY" ] && [ "$sign" = "-" ]; then echo "Notarizing needs SIGN as well." >&2; exit 1; fi
if [ -z "$SKIP_BUILD" ]; then ./build.sh; fi

out=build/release
app="$out/image/Blood Editor.app"
rm -rf "$out"
mkdir -p "$out/image"
ditto "build/Blood Editor.app" "$app"
xattr -cr "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
dmg="$out/Blood Editor $version.dmg"

# From the inside out, with the protections Apple asks for.
stamp=--timestamp
if [ "$sign" = "-" ]; then stamp=--timestamp=none; fi
for part in "$app/Contents/MacOS/be-transcribe" "$app/Contents/MacOS/be-record" "$app"; do
    codesign --force --options runtime $stamp --entitlements native/app.entitlements --sign "$sign" "$part"
done
codesign --verify --deep --strict "$app"

if [ -n "$NOTARY" ]; then
    ditto -c -k --keepParent "$app" "$out/app.zip"
    xcrun notarytool submit "$out/app.zip" --keychain-profile "$NOTARY" --wait
    xcrun stapler staple "$app"
    rm "$out/app.zip"
fi

ln -s /Applications "$out/image/Applications"
hdiutil create -quiet -volname "Blood Editor" -srcfolder "$out/image" -format UDZO "$dmg"
if [ "$sign" != "-" ]; then codesign --force $stamp --sign "$sign" "$dmg"; fi
if [ -n "$NOTARY" ]; then
    xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY" --wait
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature --verbose "$dmg"
fi
rm -rf "$out/image"
echo "Made $dmg"
if [ -z "$NOTARY" ]; then echo "Not notarized: other Macs will refuse to open it."; fi
