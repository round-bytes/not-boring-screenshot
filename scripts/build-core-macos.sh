#!/bin/bash
# Builds the Rust core as a static library and generates its Swift bindings into
# apps/macos/Generated/. Run by Xcode as a pre-build phase and by bootstrap.sh.
#
#   CONFIGURATION=Debug   (default) dev profile, host architecture only
#   CONFIGURATION=Release release profile, arm64 + x86_64 joined with lipo
#
# Outputs are only rewritten when their content changes, so Xcode does not
# rebuild the app on every run.
set -euo pipefail

# Xcode script phases do not inherit the login shell's PATH.
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:/opt/homebrew/bin:$PATH"
# Xcode's PATH also puts its own clang first, which finds no system headers without
# SDKROOT. C code in dependencies (aws-lc-sys) is built by /usr/bin/cc instead, the one a
# terminal uses, which finds the macOS SDK by itself.
export CC=/usr/bin/cc
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE="$ROOT/core"
OUT="$ROOT/apps/macos/Generated"
CONFIGURATION="${CONFIGURATION:-Debug}"
CARGO_TARGET_DIR="$CORE/target"
export CARGO_TARGET_DIR

# Xcode sets SDKROOT and friends for the app; cargo must build for the host.
unset SDKROOT IPHONEOS_DEPLOYMENT_TARGET
# Xcode also names the Xcode and toolchain in use. Build scripts of C dependencies
# (aws-lc-sys) rebuild when these change, so when they only name the defaults they are
# dropped: a build from Xcode then reuses a terminal build's output, and the other way round.
# `xcode-select -p` answers with DEVELOPER_DIR when it is set, so it is asked without it.
if [[ -n "${DEVELOPER_DIR:-}" && "$DEVELOPER_DIR" == "$(env -u DEVELOPER_DIR xcode-select -p 2>/dev/null)" ]]; then
  unset DEVELOPER_DIR
fi
if [[ "${TOOLCHAINS:-}" == "com.apple.dt.toolchain.XcodeDefault" ]]; then
  unset TOOLCHAINS
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cd "$CORE"

case "$CONFIGURATION" in
  Release)
    TARGETS=(aarch64-apple-darwin x86_64-apple-darwin)
    installed="$(rustup target list --installed)"
    for t in "${TARGETS[@]}"; do
      if ! grep -qx "$t" <<<"$installed"; then
        rustup target add "$t"
      fi
    done
    libs=()
    for t in "${TARGETS[@]}"; do
      cargo build --release --locked -p nbs-ffi --target "$t"
      libs+=("$CARGO_TARGET_DIR/$t/release/libnbs_ffi.a")
    done
    lipo -create "${libs[@]}" -output "$STAGE/libnbs_ffi.a"
    ;;
  *)
    cargo build --locked -p nbs-ffi
    cp "$CARGO_TARGET_DIR/debug/libnbs_ffi.a" "$STAGE/libnbs_ffi.a"
    ;;
esac

# Generate bindings from the library's embedded metadata.
cargo run --quiet --locked -p uniffi-bindgen -- \
  generate "$STAGE/libnbs_ffi.a" --language swift --out-dir "$STAGE/bindings"

# Copies $1 to $2 only when the content differs.
install_if_changed() {
  local src="$1" dst="$2"
  mkdir -p "$(dirname "$dst")"
  if [[ ! -f "$dst" ]] || ! cmp -s "$src" "$dst"; then
    cp "$src" "$dst"
    echo "updated ${dst#"$ROOT"/}"
  fi
}

install_if_changed "$STAGE/libnbs_ffi.a" "$OUT/libnbs_ffi.a"
install_if_changed "$STAGE/bindings/nbs_ffi.swift" "$OUT/nbs_ffi.swift"
install_if_changed "$STAGE/bindings/nbs_ffiFFI.h" "$OUT/include/nbs_ffiFFI.h"
# Clang only discovers a module map named module.modulemap on an include path.
install_if_changed "$STAGE/bindings/nbs_ffiFFI.modulemap" "$OUT/include/module.modulemap"
