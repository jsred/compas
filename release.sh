#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"

mode=${1:-prepare}
[[ "$mode" == prepare || "$mode" == sign || "$mode" == publish ]] || { echo "Uso: ./release.sh [prepare|sign|publish]" >&2; exit 2; }
repo=jsred/compas
account=jsred.compas
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build=$(plutil -extract CFBundleVersion raw Info.plist)
[[ "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' && "$build" =~ '^[1-9][0-9]*$' ]] || { echo "Versión o compilación inválida" >&2; exit 1; }
tag="v$version"
notes="releases/$version.md"
[[ -s "$notes" ]] || { echo "Faltan las notas en $notes" >&2; exit 1; }
if [[ "$mode" == publish ]]; then
    [[ -z "$(git status --porcelain)" ]] || { echo "Guardá los cambios en Git antes de publicar." >&2; exit 1; }
    head=$(git rev-parse HEAD)
    [[ "$(gh api "repos/$repo/commits/main" --jq .sha)" == "$head" ]] || { echo "El commit local debe estar en main de GitHub." >&2; exit 1; }
    previous=$(gh release list --repo "$repo" --exclude-drafts --exclude-pre-releases --limit 1 --json tagName --jq '.[0].tagName // empty')
    if [[ -n "$previous" ]]; then
        old=$(gh api "repos/$repo/contents/Info.plist?ref=$previous" -H 'Accept: application/vnd.github.raw+json')
        oldBuild=$(printf '%s\n' "$old" | plutil -extract CFBundleVersion raw -)
        [[ "$oldBuild" =~ '^[1-9][0-9]*$' ]] && (( build > oldBuild )) || { echo "Aumentá CFBundleVersion." >&2; exit 1; }
        [[ "$(printf '%s\n' "$previous" "$tag" | sort -V | tail -1)" == "$tag" && "$previous" != "$tag" ]] || { echo "Aumentá la versión publicada." >&2; exit 1; }
    fi
fi

sdk=$(./sparkle.sh)
if [[ "$mode" != prepare ]]; then
[[ "$("$sdk/bin/generate_keys" --account "$account" -p)" == "$(plutil -extract SUPublicEDKey raw Info.plist)" ]] || {
    echo "La clave de publicación del Llavero no coincide con la de Compás." >&2
    exit 1
}
fi
./test.sh
./build.sh
tmp=$(mktemp -d "$PWD/build/release.XXXXXXXX")
trap '/bin/rm -rf "$tmp"' EXIT
archive="Compas-$version-arm64.zip"
base="https://github.com/$repo/releases/download/$tag/"
ditto -c -k --keepParent --norsrc --noextattr --noacl "build/Compás.app" "$tmp/$archive"
ditto -x -k "$tmp/$archive" "$tmp/unpacked"
codesign --verify --deep --strict "$tmp/unpacked/Compás.app"
dest="build/releases/$tag"
mkdir -p "$dest"
if [[ "$mode" == prepare ]]; then
    cp "$tmp/$archive" "$dest/"
    rm -f "$dest/appcast.xml"
    echo "ZIP listo en $dest/$archive"
    exit 0
fi
cp "$notes" "$tmp/${archive%.zip}.txt"
"$sdk/bin/generate_appcast" --account "$account" --download-url-prefix "$base" --embed-release-notes "$tmp"
feed="$tmp/appcast.xml"
grep -Fq "$base$archive" "$feed"
grep -Fq "<sparkle:version>$build</sparkle:version>" "$feed"
grep -Fq '<sparkle:bundleIdentifier>local.julian.compasmusica</sparkle:bundleIdentifier>' "$feed"
"$sdk/bin/sign_update" --account "$account" --verify "$feed"
signature=$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$feed")
"$sdk/bin/sign_update" --account "$account" --verify "$tmp/$archive" "$signature"
cp "$feed" "$tmp/$archive" "$dest/"
echo "Listo en $dest"
if [[ "$mode" == publish ]]; then
    [[ "$(git rev-parse HEAD)" == "$head" && -z "$(git status --porcelain)" ]] || { echo "El código cambió durante la preparación." >&2; exit 1; }
    gh release create "$tag" --repo "$repo" --target "$head" --latest --title "Compás $version" \
        --notes-file "$notes" "$dest/$archive" "$dest/appcast.xml"
fi
