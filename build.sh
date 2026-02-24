#!/bin/bash
set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$DIR/OpenRouterMonitor.app"

echo "Building OpenRouter Monitor..."

# Clean previous build
rm -rf "$APP"

# Create .app bundle structure
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources"

# Copy Info.plist
cp "$DIR/Info.plist" "$APP/Contents/"

# Compile Swift source
swiftc -O \
    -framework Cocoa \
    -o "$APP/Contents/MacOS/OpenRouterMonitor" \
    "$DIR/OpenRouterMonitor.swift"

echo "Built: $APP"
echo ""
echo "To install:"
echo "  cp -r '$APP' /Applications/"
echo ""
echo "To run now:"
echo "  open '$APP'"
