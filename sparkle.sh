#!/bin/zsh
# Dependencia fijada. El framework y las herramientas quedan fuera del repositorio.
set -eu
cd "${0:A:h}"
version=2.11.0
digest=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
dir="$PWD/build/Sparkle-$version"
if [[ ! -d "$dir" ]]; then
    mkdir -p build
    tmp="$(mktemp -d "$PWD/build/sparkle.XXXXXXXX")"
    trap '/bin/rm -rf "$tmp"' EXIT
    curl --proto '=https' --proto-redir '=https' --retry 2 --max-time 180 -fsSL \
        "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" \
        -o "$tmp/sparkle.tar.xz"
    echo "$digest  $tmp/sparkle.tar.xz" | shasum -a 256 -c - >&2
    mkdir "$tmp/sdk"
    tar -xf "$tmp/sparkle.tar.xz" -C "$tmp/sdk"
    mv "$tmp/sdk" "$dir"
fi
echo "$dir"
