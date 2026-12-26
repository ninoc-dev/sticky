#!/bin/zsh
# Builds build/Sticky.app and signs it with the first local development certificate
# (a stable signature keeps macOS permissions between builds; falls back to ad-hoc).
cd "${0:A:h}"
# The Xcode project is generated from project.yml; without XcodeGen the one in the repository is used.
if command -v xcodegen >/dev/null; then xcodegen -q || exit 1; fi
xcodebuild -project Sticky.xcodeproj -scheme Sticky -configuration Release -derivedDataPath build/dd -quiet build 2>&1 | grep -E "error|FAILED"
[[ ${pipestatus[1]} == 0 ]] || exit 1
rm -rf build/Sticky.app; cp -R build/dd/Build/Products/Release/Sticky.app build/Sticky.app
strip -Sx build/Sticky.app/Contents/MacOS/Sticky 2>/dev/null   # debug symbols hold the paths of the Mac it was built on
id=$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID/{print $2; exit}')
codesign --force --options runtime -s "${id:--}" build/Sticky.app 2>&1 | grep -v "replacing"
echo "built build/Sticky.app"
