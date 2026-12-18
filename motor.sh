#!/bin/zsh
set -eu
umask 077
base="$HOME/Library/Application Support/Compas"
mkdir -p "$base"
tmp="$(mktemp -d "$base/descarga.XXXXXXXX")"
trap '/bin/rm -rf "$tmp"' EXIT
/usr/bin/curl -fsS --max-time 90 --proto '=https' https://soloist-builds.spotifycdn.com/soloist_release_osx_arm64.tar.gz -o "$tmp/motor.tgz"
/usr/bin/tar -xOf "$tmp/motor.tgz" soloist > "$tmp/soloist"
/bin/chmod 700 "$tmp/soloist"
/usr/bin/codesign --verify --strict -R='anchor apple generic and identifier "com.spotify.soloist" and certificate leaf[subject.OU] = "2FNC3A47ZF"' "$tmp/soloist"
"$tmp/soloist" --version
/bin/mv -f "$tmp/soloist" "$base/soloist"
