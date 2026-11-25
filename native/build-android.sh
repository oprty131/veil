#!/usr/bin/env bash
set -euo pipefail

# Build the shared Rust core for Android and place the JNI libraries where
# Gradle expects them. Requires an Android NDK and the matching Rust targets.
#
#   ANDROID_NDK_HOME=/path/to/ndk ./native/build-android.sh
#   ./native/build-android.sh --debug

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE="release"
for arg in "$@"; do
    case "$arg" in
        --debug) PROFILE="debug" ;;
        *) echo "unknown argument: $arg" >&2; exit 2 ;;
    esac
done

find_ndk() {
    if [[ -n "${ANDROID_NDK_HOME:-}" ]]; then echo "$ANDROID_NDK_HOME"; return; fi
    if [[ -n "${ANDROID_NDK_ROOT:-}" ]]; then echo "$ANDROID_NDK_ROOT"; return; fi
    local sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
    if [[ -n "$sdk" && -d "$sdk/ndk" ]]; then
        find "$sdk/ndk" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -1
        return
    fi
    return 1
}

NDK="$(find_ndk || true)"
if [[ -z "$NDK" || ! -d "$NDK/toolchains/llvm/prebuilt" ]]; then
    echo "Android NDK not found. Set ANDROID_NDK_HOME to your NDK directory." >&2
    exit 1
fi

HOST_TAG=""
case "$(uname -s)" in
    Darwin) HOST_TAG="darwin-x86_64" ;;
    Linux) HOST_TAG="linux-x86_64" ;;
    *) echo "Unsupported build host: $(uname -s)" >&2; exit 1 ;;
esac
TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/$HOST_TAG"
if [[ ! -d "$TOOLCHAIN" ]]; then
    echo "NDK toolchain not found at $TOOLCHAIN" >&2
    exit 1
fi

export PATH="$TOOLCHAIN/bin:$PATH"
API=26
OUT="$ROOT/apps/android/app/src/main/jniLibs"
mkdir -p "$OUT"

build_one() {
    local abi="$1" target="$2" clang="$3"
    local linker="$TOOLCHAIN/bin/${clang}${API}-clang"
    if [[ ! -x "$linker" ]]; then
        echo "missing Android linker: $linker" >&2
        exit 1
    fi
    local upper
    upper="$(echo "$target" | tr '[:lower:]-' '[:upper:]_')"
    export "CARGO_TARGET_${upper}_LINKER=$linker"
    export "CC_${target//-/_}=$linker"
    export "AR_${target//-/_}=$TOOLCHAIN/bin/llvm-ar"
    export RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384"
    echo "→ $target ($abi)"
    if [[ "$PROFILE" == "release" ]]; then
        ( cd "$ROOT/native/veil-core" && cargo build --target "$target" --release )
    else
        ( cd "$ROOT/native/veil-core" && cargo build --target "$target" )
    fi
    local src="$ROOT/native/veil-core/target/$target/$PROFILE/libveil_core.so"
    mkdir -p "$OUT/$abi"
    cp "$src" "$OUT/$abi/libveil_core.so"
    "$TOOLCHAIN/bin/llvm-strip" --strip-unneeded "$OUT/$abi/libveil_core.so" 2>/dev/null || true
}

# Install the Rust targets once if they are missing.
for target in aarch64-linux-android armv7-linux-androideabi x86_64-linux-android i686-linux-android; do
    rustup target add "$target" >/dev/null 2>&1 || true
done

build_one arm64-v8a aarch64-linux-android aarch64-linux-android
build_one armeabi-v7a armv7-linux-androideabi armv7a-linux-androideabi
build_one x86_64 x86_64-linux-android x86_64-linux-android
build_one x86 i686-linux-android i686-linux-android

echo "Android core libraries written to $OUT"
