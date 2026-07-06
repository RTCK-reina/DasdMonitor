#!/usr/bin/env bash
# DasdMonitor build script — single-file swiftc build into an .app bundle.
# 要 Xcode か Command Line Tools（swiftc）。App Sandbox は使わない（生成物は非サンドボックス）。
set -euo pipefail
cd "$(dirname "$0")"

APP="$PWD/build/DasdMonitor.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

defaults write "$APP/Contents/Info" CFBundleExecutable DasdMonitor
defaults write "$APP/Contents/Info" CFBundleIdentifier app.rtck.dasdmonitor
defaults write "$APP/Contents/Info" CFBundleName DasdMonitor
defaults write "$APP/Contents/Info" CFBundlePackageType APPL
defaults write "$APP/Contents/Info" CFBundleShortVersionString 1.0
defaults write "$APP/Contents/Info" LSUIElement -bool true

swiftc -parse-as-library -O DasdMonitorApp.swift \
  -framework SwiftUI -framework AppKit \
  -o "$APP/Contents/MacOS/DasdMonitor"

codesign --force --sign - "$APP"
echo "Built: $APP"
echo "Run:   open \"$APP\""
