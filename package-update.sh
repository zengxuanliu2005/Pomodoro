#!/bin/zsh -f
# Package an already built release. Private keys stay in the login keychain.
set -eu
umask 077
cd "${0:A:h}"
work="${POMODORO_BUILD_DIR:-$PWD/.build}"
app=$(<"$work/release.path")
signer="$work/sparkle-2.11.0/bin/sign_update"
account=zengxuanliu2005.Pomodoro
repo=https://github.com/zengxuanliu2005/Pomodoro
codesign --verify --strict --deep "$app"
cmp Info.plist "$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build=$(plutil -extract CFBundleVersion raw Info.plist)
bundle=$(plutil -extract CFBundleIdentifier raw Info.plist)
minimum=$(plutil -extract LSMinimumSystemVersion raw Info.plist)
publicKey=$(plutil -extract SUPublicEDKey raw Info.plist)
[[ "$publicKey" == "$("$work/sparkle-2.11.0/bin/generate_keys" --account "$account" -p)" ]]
out=$(mktemp -d "$work/update-XXXXXXXX")
archive="Pomodoro-$version-arm64.zip"
ditto -c -k --norsrc --keepParent "$app" "$out/$archive"
signature=$("$signer" --account "$account" -p "$out/$archive")
"$signer" --account "$account" --verify "$out/$archive" "$signature"
size=$(stat -f %z "$out/$archive")
cat > "$out/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel>
    <title>番茄钟</title>
    <sparkle:bundleIdentifier>$bundle</sparkle:bundleIdentifier>
    <item>
        <title>番茄钟 $version</title>
        <sparkle:version>$build</sparkle:version>
        <sparkle:shortVersionString>$version</sparkle:shortVersionString>
        <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
        <enclosure url="$repo/releases/download/v$version/$archive" type="application/octet-stream"
                   length="$size" sparkle:edSignature="$signature" />
    </item>
</channel>
</rss>
XML
"$signer" --account "$account" "$out/appcast.xml"
"$signer" --account "$account" --verify "$out/appcast.xml"
print -r -- "$out"
