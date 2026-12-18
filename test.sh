#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
sdk=$(./sparkle.sh)
out="$PWD/build/coverage"
mkdir -p "$out"
swiftc -parse-as-library -D TESTING -swift-version 5 -target arm64-apple-macos13.0 \
    -profile-generate -profile-coverage-mapping -F "$sdk" -framework Sparkle \
    -Xlinker -rpath -Xlinker "$sdk" *.swift MediaLauncher/*.swift Tests/*.swift -o "$out/test"
rm -f "$out/tests.profraw" "$out/cli.profraw"
LLVM_PROFILE_FILE="$out/cli.profraw" "$out/test" --enable-media-launch
LLVM_PROFILE_FILE="$out/tests.profraw" "$out/test"
xcrun llvm-profdata merge -sparse "$out/tests.profraw" "$out/cli.profraw" -o "$out/tests.profdata"
args=("$out/test" -instr-profile="$out/tests.profdata" -ignore-filename-regex='/Tests/')
xcrun llvm-cov report "${args[@]}" | tee "$out/report.txt"
xcrun llvm-cov show "${args[@]}" -format=html -output-dir="$out/html"
xcrun llvm-cov export "${args[@]}" -summary-only > "$out/summary.json"
python3 Tests/coverage.py "$out/summary.json"
