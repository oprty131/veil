#!/usr/bin/env bash
set -euo pipefail

# Build the shared Rust core as a static library for the current Xcode platform.
# Invoked from the VeilCore framework target before linking.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CORE="$ROOT/native/veil-core"
DEST="$ROOT/apps/apple/Libraries/${PLATFORM_NAME:-macosx}"
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-17.0}"

CARGO_BIN="${CARGO:-}"
if [ -z "$CARGO_BIN" ]; then CARGO_BIN="$(command -v cargo || true)"; fi
if [ -z "$CARGO_BIN" ]; then
  echo "error: cargo was not found. Install Rust from https://rustup.rs" >&2
  exit 1
fi

platform="${PLATFORM_NAME:-macosx}"
case "$platform" in
  iphoneos) targets=("aarch64-apple-ios") ;;
  iphonesimulator) targets=("aarch64-apple-ios-sim" "x86_64-apple-ios") ;;
  macosx) targets=("aarch64-apple-darwin" "x86_64-apple-darwin") ;;
  *) echo "error: unsupported Apple platform '$platform'" >&2; exit 1 ;;
esac

archs="${ARCHS:-}"
built=()
for target in "${targets[@]}"; do
  if [ -n "$archs" ]; then
    case "$target" in
      aarch64-apple-ios|aarch64-apple-ios-sim) arch=arm64 ;;
      x86_64-apple-ios|x86_64-apple-darwin) arch=x86_64 ;;
      aarch64-apple-darwin) arch=arm64 ;;
      *) arch="" ;;
    esac
    if [ -n "$arch" ] && [[ " $archs " != *" $arch "* ]]; then continue; fi
  fi
  if ! "$CARGO_BIN" build --manifest-path "$CORE/Cargo.toml" --release --target "$target"; then
    echo "error: failed to build $target" >&2
    echo "Install the target with: rustup target add $target" >&2
    exit 1
  fi
  built+=("$CORE/target/$target/release/libveil_core.a")
done

if [ "${#built[@]}" -eq 0 ]; then
  echo "error: no Rust target matched ARCHS='$archs' for $platform" >&2
  exit 1
fi

mkdir -p "$DEST"
if [ "${#built[@]}" -eq 1 ]; then
  cp "${built[0]}" "$DEST/libveil_core.a"
else
  xcrun lipo -create "${built[@]}" -output "$DEST/libveil_core.a"
fi
echo "Veil core -> $DEST/libveil_core.a"