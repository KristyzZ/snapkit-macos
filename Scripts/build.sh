#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
xcodebuild -project SnapKit.xcodeproj -scheme SnapKit -configuration Release -derivedDataPath build ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY=- build
if [[ -n "${SNAPKIT_SIGN_IDENTITY:-}" ]]; then
  codesign --force --sign "$SNAPKIT_SIGN_IDENTITY" --timestamp=none build/Build/Products/Release/SnapKit.app
  codesign --verify --strict build/Build/Products/Release/SnapKit.app
fi
