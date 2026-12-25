#!/bin/bash
# Runs the Android app's connection code against a stand-in Mac made of the released Swift
# code, and against the Windows companion without Windows when windows/ is there:
#
#     bash tools/interop-computer/run.sh
#
# Needs a Mac with Xcode, JAVA_HOME (Java 21) and ANDROID_HOME, and for Windows also Rust.
# PRETEND_PC=<path> uses a pretend companion that is built already.
set -euo pipefail
cd "$(dirname "$0")/../.."

if [[ ! -x "${JAVA_HOME:-}/bin/java" ]]; then
    echo "Set JAVA_HOME to a Java 21 first." >&2
    exit 2
fi

swift build --package-path tools/interop-computer
computers=("-Pmac=$(swift build --package-path tools/interop-computer --show-bin-path)/interop-computer")

pretend="${PRETEND_PC:-}"
if [[ -z "$pretend" && -d windows ]]; then
    pretend="$PWD/windows/target/debug/examples/pretend"
    if [[ ! -x "$pretend" ]]; then
        if ! command -v cargo >/dev/null; then
            echo "windows/ is there, but neither cargo nor $pretend." >&2
            exit 2
        fi
        (cd windows && CARGO_TARGET_DIR="$PWD/target" cargo build --locked -p companion --example pretend)
    fi
fi
if [[ -n "$pretend" ]]; then
    if [[ ! -x "$pretend" ]]; then
        echo "Can’t run $pretend." >&2
        exit 2
    fi
    computers+=("-Ppc=$pretend")
else
    echo "No windows/ here, so only the Mac is tested."
fi

android/gradlew -p android --quiet --console=plain :protocol:interop "${computers[@]}"
