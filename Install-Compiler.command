#!/bin/bash
set -euo pipefail
if [[ "$(uname -s)" != Darwin ]]; then
    echo "Jockey requires macOS. Run this script on your Mac."
    exit 1
fi
if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swiftc >/dev/null 2>&1 ||
   ! xcrun --find clang >/dev/null 2>&1 || ! xcrun --sdk macosx --show-sdk-path >/dev/null 2>&1; then
    echo "Complete Apple's Command Line Tools installation, then run bash Build.command again."
    xcode-select --install || echo "If already installed, check your active Xcode toolchain or Software Update."
    exit 1
fi
xcrun swiftc --version
xcrun clang --version
xcrun swift package --version
