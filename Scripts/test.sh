#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/tests
sources=(Models/*.swift Core/*.swift Features/*.swift App/AppController.swift Tests/CoreTests.swift)
xcrun swiftc -O -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx15.0" -o build/tests/CoreTests "${sources[@]}"
./build/tests/CoreTests "$@"
