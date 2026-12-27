#!/bin/sh
set -eu
cd "$(dirname "$0")"
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
xcrun --sdk iphoneos clang \
  -arch arm64 \
  -miphoneos-version-min=15.0 \
  -isysroot "$sdk" \
  -fobjc-arc \
  -fblocks \
  -dynamiclib \
  -Wl,-install_name,@rpath/SideStoreGSHeaders.dylib \
  -framework Foundation \
  -lobjc \
  SideStoreGSHeaders.m \
  -o SideStoreGSHeaders.dylib
echo 'Built SideStoreGSHeaders.dylib (arm64/iPhoneOS). Import it through LiveContainer to sign it.'
