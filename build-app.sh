#!/bin/zsh
set -euo pipefail

ROOT_DIR="${0:A:h}"
APP_NAME="MetaStrip"
BUILD_DIR="$ROOT_DIR/.build/release"
APP_DIR="$ROOT_DIR/dist/$APP_NAME.app"
DEFAULT_SDK="$(xcrun --sdk macosx --show-sdk-path)"
COMPATIBLE_SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk"

# Some Command Line Tools releases ship a default SDK whose Swift modules were
# produced by a different compiler patch version. The bundled 15.4 SDK remains
# compatible with newer Swift compilers and is preferred when available.
if [[ -d "$COMPATIBLE_SDK" ]]; then
    SDK_PATH="$COMPATIBLE_SDK"
else
    SDK_PATH="$DEFAULT_SDK"
fi

cd "$ROOT_DIR"
mkdir -p "$BUILD_DIR"
CLANG_MODULE_CACHE_PATH="$BUILD_DIR/ModuleCache" swiftc \
    -O \
    -parse-as-library \
    -sdk "$SDK_PATH" \
    -target "$(uname -m)-apple-macosx14.0" \
    Sources/MetaStrip/*.swift \
    -o "$BUILD_DIR/$APP_NAME"

mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BUILD_DIR/$APP_NAME" "$APP_DIR/Contents/MacOS/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$ROOT_DIR/Resources/LICENSE.txt" "$APP_DIR/Contents/Resources/LICENSE.txt"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
codesign --force --deep --sign - "$APP_DIR"

echo "Built $APP_DIR"
