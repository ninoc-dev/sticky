#!/bin/zsh
# Makes build/Sticky.dmg: the app signed for distribution, in a window that shows where to drag it.
# Notarising is a separate, deliberate step (./notarize.sh) because it uploads the file to Apple.
cd "${0:A:h}"
./build.sh || exit 1
id=$(security find-identity -v -p codesigning | awk '/Developer ID Application/{print $2; exit}')
[[ -n $id ]] || { echo "No 'Developer ID Application' certificate found"; exit 1; }
W=$(mktemp -d); mkdir $W/art
cp -R build/Sticky.app $W/Sticky.app
codesign --force --options runtime --timestamp -s $id $W/Sticky.app 2>&1 | grep -v replacing
codesign --verify --strict --deep $W/Sticky.app || exit 1
$W/Sticky.app/Contents/MacOS/Sticky --dmg-art $W/art
[[ -x build/venv/bin/dmgbuild ]] || { python3 -m venv build/venv && build/venv/bin/pip -q install dmgbuild==1.6.5 2>/dev/null; }
rm -f build/Sticky.dmg
build/venv/bin/dmgbuild -s Tools/dmg_settings.py -D app=$W/Sticky.app -D art=$W/art "Sticky" build/Sticky.dmg >/dev/null || exit 1
codesign --timestamp -s $id build/Sticky.dmg && echo "made build/Sticky.dmg ($(du -h build/Sticky.dmg | cut -f1 | tr -d ' '))"
# the app has to be intact on the disk too: a stray Finder attribute there breaks its signature
M=$(mktemp -d); hdiutil attach build/Sticky.dmg -nobrowse -readonly -mountpoint $M >/dev/null 2>&1
codesign --verify --strict --deep $M/Sticky.app; ok=$?
hdiutil detach $M >/dev/null 2>&1; exit $ok
