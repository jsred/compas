#!/bin/zsh
set -eu
cd "${0:A:h}"
app="build/Compás.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp motor.sh "$app/Contents/Resources/"
swiftc -swift-version 5 -O -target arm64-apple-macos13.0 main.swift Playlists.swift -o "$app/Contents/MacOS/Compas"
codesign -fs - --identifier local.julian.compasmusica "$app"
codesign --verify --strict "$app"
