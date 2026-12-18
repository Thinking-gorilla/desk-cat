#!/bin/zsh
# DeskCat.app 을 만든다.
#   ./build.sh run   만든 뒤 바로 실행
#   ./build.sh dmg   애플 실리콘·인텔 겸용으로 만들고 build/DeskCat-<버전>.dmg 로 묶기
set -e
cd ${0:A:h}
app=build/DeskCat.app
version=1.0
archs=($(uname -m)); [[ $1 == dmg ]] && archs=(arm64 x86_64)
rm -rf $app && mkdir -p $app/Contents/MacOS $app/Contents/Resources
tmp=$(mktemp -d); trap 'rm -rf $tmp' EXIT
for a in $archs; do swiftc -O -swift-version 5 -target $a-apple-macos14.0 Sources/*.swift -o $tmp/$a; done
lipo -create $tmp/${^archs} -output $app/Contents/MacOS/DeskCat
cp -R Resources/cat-styles $app/Contents/Resources/
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns $app/Contents/Resources/
cat > $app/Contents/Info.plist <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.usenine.deskcat</string>
<key>CFBundleName</key><string>DeskCat</string>
<key>CFBundleDisplayName</key><string>바닥 고양이</string>
<key>CFBundleExecutable</key><string>DeskCat</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PL
codesign --force -s - $app
echo "완료: $PWD/$app"
if [[ $1 == run ]]; then pkill -x DeskCat || true; sleep 0.3; open $app; fi
if [[ $1 == dmg ]]; then
  mkdir $tmp/dmg && cp -R $app $tmp/dmg/ && ln -s /Applications $tmp/dmg/Applications
  hdiutil create -quiet -ov -volname "바닥 고양이" -srcfolder $tmp/dmg -format UDZO build/DeskCat-$version.dmg
  echo "완료: $PWD/build/DeskCat-$version.dmg"
fi
