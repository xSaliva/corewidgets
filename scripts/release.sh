#!/bin/zsh
# Builds, signs and notarizes the ckesid.gr edition. Usage: scripts/release.sh OUTPUT_FOLDER
# Leaves OUTPUT_FOLDER/CoreWidgets-<version>.dmg and appcast.xml. Set the version and build in the project first; the build must grow every time.
# Update notes: docs/release-notes.html. Update signing key: ~/.config/corewidgets/sparkle-private.b64. Losing it means no more updates.
set -euo pipefail
cd "${0:A:h}/.."
OUT=${1:?output folder}; mkdir -p $OUT; OUT=${OUT:A}
ID=${SIGN_ID:-"Developer ID Application: Christos Kesidis (WVSKCVUS7T)"}
# ASC_ENV: a file that sets ASC_KEY_PATH, ASC_KEY_ID and ASC_ISSUER_ID for notarization. Never commit it.
set -a; . "${ASC_ENV:?set ASC_ENV to your notarization env file}"; set +a
notarize() {
  local r; r=$(xcrun notarytool submit $1 --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait --timeout 15m 2>&1) || true
  print -r -- "$r" | grep -q "status: Accepted" || { print -r -- "$r"; exit 1 }
}
xcodebuild -project CoreWidgets.xcodeproj -scheme CoreWidgets -configuration Release -derivedDataPath $OUT/build \
  CODE_SIGN_IDENTITY="Developer ID Application" OTHER_CODE_SIGN_FLAGS=--timestamp CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build > $OUT/build.log 2>&1 \
  || { grep "error:" $OUT/build.log; exit 1 }
rm -rf $OUT/root; mkdir -p $OUT/root; APP=$OUT/root/CoreWidgets.app
ditto $OUT/build/Build/Products/Release/CoreWidgets.app $APP
# Xcode signs only the outside of Sparkle; its helpers need our signature too, from the inside out.
F=$APP/Contents/Frameworks/Sparkle.framework/Versions/B
for x in $F/XPCServices/*.xpc(N) $F/Autoupdate $F/Updater.app; do codesign -f -s "$ID" -o runtime --timestamp --preserve-metadata=entitlements $x; done
codesign -f -s "$ID" -o runtime --timestamp $APP/Contents/Frameworks/Sparkle.framework
codesign -f -s "$ID" -o runtime --timestamp --preserve-metadata=entitlements,requirements $APP
codesign --verify --deep --strict $APP
V=$(plutil -extract CFBundleShortVersionString raw $APP/Contents/Info.plist); B=$(plutil -extract CFBundleVersion raw $APP/Contents/Info.plist)
ditto -c -k --keepParent $APP $OUT/app.zip; notarize $OUT/app.zip; xcrun stapler staple -q $APP
ln -sfn /Applications $OUT/root/Applications; DMG=$OUT/CoreWidgets-$V.dmg
hdiutil create -quiet -ov -volname CoreWidgets -srcfolder $OUT/root -fs HFS+ -format UDZO -imagekey zlib-level=9 $DMG
codesign -s "$ID" --timestamp $DMG; notarize $DMG; xcrun stapler staple -q $DMG
spctl -a -t open --context context:primary-signature $DMG; spctl -a $APP
SIGN=$(find $OUT/build/SourcePackages/artifacts -path '*bin/sign_update' | head -1)
SIG=$($SIGN --ed-key-file ${SPARKLE_KEY:-~/.config/corewidgets/sparkle-private.b64} $DMG)          # sparkle:edSignature="…" length="…"
cat > $OUT/appcast.xml <<X
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>CoreWidgets</title>
<item><title>CoreWidgets $V</title><pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
<sparkle:version>$B</sparkle:version><sparkle:shortVersionString>$V</sparkle:shortVersionString><sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
<description><![CDATA[$(<docs/release-notes.html)]]></description>
<enclosure url="https://ckesid.gr/assets/palmos/corewidgets/CoreWidgets-$V.dmg" type="application/octet-stream" $SIG /></item>
</channel></rss>
X
xmllint --noout $OUT/appcast.xml; echo "CoreWidgets $V ($B): $DMG"
