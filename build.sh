#!/bin/zsh
set -eu
cd "${0:A:h}"
sdk=$(./sparkle.sh)
app="build/Compás.app"
mkdir -p "$app/Contents/Frameworks"
ditto "$sdk/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
helper="$app/Contents/Library/LoginItems/CompasMediaLauncher.app"
mkdir -p "$helper/Contents/MacOS"

# macOS usa representaciones distintas para pantallas estándar y Retina.
icons="build/Compas.iconset"
mkdir -p "$icons"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/Compas.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size * 2))" "$((size * 2))" Assets/Compas.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil --convert icns "$icons" --output "$app/Contents/Resources/Compas.icns"

cp MediaLauncher/Info.plist "$helper/Contents/"
swiftc -parse-as-library -swift-version 5 -O -target arm64-apple-macos13.0 -D MEDIA_LAUNCHER MediaLauncher/Launcher.swift MediaLaunch.swift -o "$helper/Contents/MacOS/CompasMediaLauncher"
codesign -fs - --identifier local.julian.compasmusica.media-launcher "$helper"
cp Info.plist "$app/Contents/"
cp motor.sh LICENSE "$app/Contents/Resources/"
cp "$sdk/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
swiftc -parse-as-library -swift-version 5 -O -target arm64-apple-macos13.0 main.swift Playlists.swift Artwork.swift Spotify.swift Search.swift MediaControls.swift MediaLaunch.swift Updates.swift -F "$sdk" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$app/Contents/MacOS/Compas"
codesign -fs - --identifier local.julian.compasmusica "$app"
codesign --verify --deep --strict "$app"
