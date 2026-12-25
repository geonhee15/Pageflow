#!/bin/zsh
# Xcode 없이 Command Line Tools만 있어도 테스트가 돌도록 Swift Testing 경로를 넘긴다.
set -e
cd "${0:h}/.."
CLT=/Library/Developer/CommandLineTools/Library/Developer
if [[ "$(xcode-select -p)" == *CommandLineTools* && -d $CLT/Frameworks/Testing.framework ]]; then
  swift test -Xswiftc -F$CLT/Frameworks -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
    -Xlinker -F$CLT/Frameworks -Xlinker -rpath -Xlinker $CLT/Frameworks \
    -Xlinker -rpath -Xlinker $CLT/usr/lib "$@"
else
  swift test "$@"
fi
