#!/bin/sh
# Makes the .deb and the .rpm and puts them in dist/. Run it in the machine of
# the Dockerfile beside it.
#   package.sh [x86_64]     for this machine's kind, or for a 64-bit PC
set -e
cd "$(dirname "$0")/.."
DIST=$(cd ../../.. && pwd)/dist
mkdir -p "$DIST"
TARGET=${CARGO_TARGET_DIR:-$PWD/target}

if [ "$1" = x86_64 ] && [ "$(uname -m)" != x86_64 ]; then
    GNU=x86_64-unknown-linux-gnu
    INTEL=/intel/usr
    export PKG_CONFIG_ALLOW_CROSS=1 PKG_CONFIG_SYSROOT_DIR=/intel
    export PKG_CONFIG_LIBDIR=$INTEL/lib/x86_64-linux-gnu/pkgconfig:$INTEL/share/pkgconfig
    export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER=x86_64-linux-gnu-gcc
    export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_RUSTFLAGS="-L $INTEL/lib/x86_64-linux-gnu -C link-arg=-Wl,-rpath-link,$INTEL/lib/x86_64-linux-gnu -C link-arg=--sysroot=/intel"
    export CC_x86_64_unknown_linux_gnu=x86_64-linux-gnu-gcc CXX_x86_64_unknown_linux_gnu=x86_64-linux-gnu-g++
    export BINDGEN_EXTRA_CLANG_ARGS_x86_64_unknown_linux_gnu="--sysroot=/intel --target=x86_64-linux-gnu"
else
    GNU=$(rustc -vV | sed -n 's/^host: //p')
fi
cargo build --release --target "$GNU"
cargo deb --no-build --no-strip --target "$GNU" --output "$DIST"
cargo generate-rpm --target "$GNU" --target-dir "$TARGET" --auto-req disabled --output "$DIST"
