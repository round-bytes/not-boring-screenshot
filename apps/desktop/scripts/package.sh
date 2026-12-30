#!/bin/sh
# Makes the installers and puts them in dist/.
#   package.sh windows              on a Mac or Linux with mingw-w64 and makensis
#   package.sh linux [x86_64]       in the machine of linux.Dockerfile
set -e
cd "$(dirname "$0")/../src-tauri"
DIST=$(cd ../../.. && pwd)/dist
mkdir -p "$DIST"
TARGET=${CARGO_TARGET_DIR:-$PWD/target}

case "$1" in
windows)
    GNU=x86_64-pc-windows-gnu
    # makensis crashes without a language.
    LC_ALL=en_US.UTF-8 cargo tauri build --target $GNU --bundles nsis
    # These belong to the compiler, and no PC has them.
    if x86_64-w64-mingw32-objdump -p "$TARGET/$GNU/release/not-boring-screenshot.exe" | grep -iE 'DLL Name: (libstdc|libgcc|libwinpthread)'; then
        echo "The app needs a DLL that a PC does not have." >&2
        exit 1
    fi
    cp "$TARGET/$GNU/release/bundle/nsis/"*-setup.exe "$DIST/"
    ;;
linux)
    if [ "$2" = x86_64 ] && [ "$(uname -m)" != x86_64 ]; then
        GNU=x86_64-unknown-linux-gnu
        INTEL=/intel/usr
        export PKG_CONFIG_ALLOW_CROSS=1 PKG_CONFIG_SYSROOT_DIR=/intel
        export PKG_CONFIG_LIBDIR=$INTEL/lib/x86_64-linux-gnu/pkgconfig:$INTEL/share/pkgconfig
        export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER=x86_64-linux-gnu-gcc
        export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_RUSTFLAGS="-L $INTEL/lib/x86_64-linux-gnu -C link-arg=-Wl,-rpath-link,$INTEL/lib/x86_64-linux-gnu -C link-arg=--sysroot=/intel"
        export CC_x86_64_unknown_linux_gnu=x86_64-linux-gnu-gcc CXX_x86_64_unknown_linux_gnu=x86_64-linux-gnu-g++
        export BINDGEN_EXTRA_CLANG_ARGS_x86_64_unknown_linux_gnu="--sysroot=/intel --target=x86_64-linux-gnu"
        cargo tauri build --target $GNU --bundles deb,rpm
        TARGET=$TARGET/$GNU
    else
        cargo tauri build --bundles deb,rpm
    fi
    cp "$TARGET/release/bundle/deb/"*.deb "$TARGET/release/bundle/rpm/"*.rpm "$DIST/"
    ;;
*)
    sed -n '2,5p' "$0" >&2
    exit 1
    ;;
esac
