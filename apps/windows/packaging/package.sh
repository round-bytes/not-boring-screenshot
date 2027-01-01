#!/bin/sh
# Makes the Windows installer and puts it in dist/. Runs on a Mac, on Linux or
# in Git Bash on Windows, with mingw-w64 and makensis.
set -e
cd "$(dirname "$0")/.."
DIST=$(cd ../.. && pwd)/dist
mkdir -p "$DIST"
GNU=x86_64-pc-windows-gnu
PROGRAM=${CARGO_TARGET_DIR:-$PWD/target}/$GNU/release/openshot.exe
VERSION=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)

# Without Google's client, the people who install the app cannot just sign in.
# It comes from where ../../core/crates/openshot-shared/build.rs reads it.
for KEY in NBS_GOOGLE_CLIENT_ID NBS_GOOGLE_CLIENT_SECRET; do
    printenv "$KEY" | grep -q . ||
        grep -qE "^[[:space:]]*$KEY[[:space:]]*=[[:space:]]*[^[:space:]]" ../macos/Config/Local.xcconfig 2>/dev/null || {
        echo "$KEY is missing: put it in apps/macos/Config/Local.xcconfig (docs/google-drive-setup.md)." >&2
        exit 1
    }
done

cargo build --release --target $GNU
# These belong to the compiler, and no PC has them.
OBJDUMP=$(command -v x86_64-w64-mingw32-objdump || command -v objdump)
if "$OBJDUMP" -p "$PROGRAM" | grep -iE 'DLL Name: (libstdc|libgcc|libwinpthread)'; then
    echo "The app needs a DLL that a PC does not have." >&2
    exit 1
fi
# makensis on Windows finds files by Windows paths only.
native() { if command -v cygpath >/dev/null; then cygpath -w "$1"; else echo "$1"; fi; }
# makensis crashes without a language.
LC_ALL=en_US.UTF-8 makensis -V2 -DVERSION="$VERSION" -DPROGRAM="$(native "$PROGRAM")" \
    -DNOTICES="$(native "$PWD/../../core/crates/openshot-shared/THIRD-PARTY-NOTICES.md")" -DLICENSE="$(native "$PWD/../../LICENSE")" \
    -DICON="$(native "$PWD/../../core/crates/openshot-shared/icons/icon.ico")" \
    -DOUT="$(native "$DIST/Openshot_${VERSION}_x64-setup.exe")" packaging/installer.nsi
