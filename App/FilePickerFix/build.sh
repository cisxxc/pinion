#!/bin/bash
# Run by Xcode while it builds Pinion. The result isn't called .dylib, as it's something that Pinion
# carries for other apps, and not a part of Pinion.
set -euo pipefail
xcrun clang -dynamiclib -fobjc-arc -fmodules -Os -Wall -Werror -Wno-deprecated-declarations \
    -isysroot "$SDKROOT" -target "arm64-apple-ios16.0${LLVM_TARGET_TRIPLE_SUFFIX:-}" \
    -install_name @rpath/FilePickerFix.dylib -framework UIKit -framework UniformTypeIdentifiers -framework Foundation \
    "$SRCROOT/FilePickerFix/FilePickerFix.m" -o "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/FilePickerFix.bin"
