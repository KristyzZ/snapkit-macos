#!/bin/zsh
# Regenerates docs/images from synthetic content. The app needs Screen Recording access, and
# only its own windows are captured. Avoid touching the mouse while it runs.
set -eu
cd "$(dirname "$0")/.."
swift Scripts/make-icon.swift
open -n -W build/Build/Products/Release/SnapKit.app --args --render-docs "$PWD/docs/images"
