#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"

echo "Building Compás and verifying signatures…"
./build.sh
echo "Running tests and checking coverage…"
./test.sh
echo "CI passed. Coverage report: $PWD/build/coverage/html/index.html"
