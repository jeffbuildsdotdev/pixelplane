#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

# Swift Testing (`import Testing`) ships with the Swift toolchain, not
# Xcode, but under Command Line Tools only its framework and one interop
# dylib are NOT on the default search paths `swift test` uses (confirmed:
# missing from PATH/SDK defaults, present on disk under
# /Library/Developer/CommandLineTools/Library/Developer/{Frameworks,usr/lib}).
# XCTest itself is genuinely absent under CLT (not just unwired), which is
# why this project uses Swift Testing instead. Without these flags,
# `swift test` fails first with "no such module 'Testing'", then after
# fixing the framework search path, fails again with a missing
# lib_TestingInterop.dylib at runtime.
FRAMEWORKS_PATH="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
LIB_PATH="/Library/Developer/CommandLineTools/Library/Developer/usr/lib"

swift test \
  -Xswiftc -F -Xswiftc "$FRAMEWORKS_PATH" \
  -Xlinker -F -Xlinker "$FRAMEWORKS_PATH" \
  -Xlinker -rpath -Xlinker "$FRAMEWORKS_PATH" \
  -Xlinker -L -Xlinker "$LIB_PATH" \
  -Xlinker -rpath -Xlinker "$LIB_PATH"
