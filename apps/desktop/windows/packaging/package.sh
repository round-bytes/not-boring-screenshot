#!/bin/sh
# Makes the Windows installer and puts it in dist/. Runs on a Mac or Linux
# with mingw-w64 and makensis.
set -e
cd "$(dirname "$0")/.."
DIST=$(cd ../../.. && pwd)/dist
mkdir -p "$DIST"
GNU=x86_64-pc-windows-gnu
PROGRAM=${CARGO_TARGET_DIR:-$PWD/target}/$GNU/release/openshot.exe
VERSION=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)

cargo build --release --target $GNU
# These belong to the compiler, and no PC has them.
if x86_64-w64-mingw32-objdump -p "$PROGRAM" | grep -iE 'DLL Name: (libstdc|libgcc|libwinpthread)'; then
    echo "The app needs a DLL that a PC does not have." >&2
    exit 1
fi
# makensis crashes without a language.
LC_ALL=en_US.UTF-8 makensis -V2 -DVERSION="$VERSION" -DPROGRAM="$PROGRAM" \
    -DNOTICES="$PWD/../shared/THIRD-PARTY-NOTICES.md" -DLICENSE="$PWD/../../../LICENSE" \
    -DICON="$PWD/../shared/icons/icon.ico" \
    -DOUT="$DIST/Openshot_${VERSION}_x64-setup.exe" packaging/installer.nsi
