#!/bin/zsh
# 인텔과 Apple 실리콘에서 모두 도는 앱을 만들어 build/release에 DMG로 묶는다.
set -e
cd "${0:h}/.."
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
OUT=build/release; STAGE=$OUT/stage; APP=$STAGE/Pageflow.app
rm -rf $OUT; mkdir -p $APP/Contents/{MacOS,Resources}

BINS=()
for arch in arm64 x86_64; do
  opts=(-c release --product Pageflow --triple $arch-apple-macosx15.0 --scratch-path .build/$arch)
  swift build $opts
  BINS+="$(swift build $opts --show-bin-path)/Pageflow"
done
lipo -create $BINS -output $APP/Contents/MacOS/Pageflow
strip -x $APP/Contents/MacOS/Pageflow
cp Resources/Info.plist $APP/Contents/
cp Resources/AppIcon.icns Resources/Welcome.md $APP/Contents/Resources/
codesign --force --sign "${SIGN_IDENTITY:--}" $APP
codesign --verify --strict $APP

ln -s /Applications $STAGE/Applications
DMG=$OUT/Pageflow-$VERSION.dmg
hdiutil create -quiet -volname "Pageflow $VERSION" -srcfolder $STAGE -format UDZO $DMG
rm -rf $STAGE
echo "완성: $DMG"
shasum -a 256 $DMG
