#!/bin/zsh
# build/Pageflow.app을 만든다. Xcode 없이 Command Line Tools만 있으면 된다.
set -e
cd "${0:h}/.."
APP=build/Pageflow.app
swift build -c release --product Pageflow
BIN=$(swift build -c release --show-bin-path)

if [[ ! -f Resources/AppIcon.icns || "$1" == "--icon" ]]; then
  swift build -c release --product IconForge
  SET=$(mktemp -d)/AppIcon.iconset; mkdir -p $SET
  "$BIN/IconForge" $SET/full.png 1024
  for s in 16 32 128 256 512; do
    sips -z $s $s $SET/full.png --out $SET/icon_${s}x${s}.png >/dev/null
    sips -z $((s*2)) $((s*2)) $SET/full.png --out $SET/icon_${s}x${s}@2x.png >/dev/null
  done
  cp $SET/full.png docs/icon.png; rm $SET/full.png
  iconutil -c icns $SET -o Resources/AppIcon.icns
fi

rm -rf $APP
mkdir -p $APP/Contents/{MacOS,Resources}
cp "$BIN/Pageflow" $APP/Contents/MacOS/
cp Resources/Info.plist $APP/Contents/
cp Resources/AppIcon.icns Resources/Welcome.md $APP/Contents/Resources/
codesign --force --sign "${SIGN_IDENTITY:--}" $APP
echo "완성: $APP"
