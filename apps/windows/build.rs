//! Puts the icon, the version and the manifest into the program, and the C++
//! library of the video encoder: a PC has none (see .cargo/config.toml).

use std::path::PathBuf;
use std::process::Command;

fn main() {
    println!("cargo:rerun-if-changed=openshot.manifest");
    println!("cargo:rerun-if-changed=../../core/crates/openshot-shared/icons/icon.ico");
    let target = std::env::var("TARGET").unwrap_or_default();
    if target != "x86_64-pc-windows-gnu" {
        return;
    }
    let version = env!("CARGO_PKG_VERSION");
    let numbers = version.replace('.', ",");
    let script = format!(
        "1 ICON \"../../core/crates/openshot-shared/icons/icon.ico\"\n1 24 \"openshot.manifest\"\n1 VERSIONINFO\nFILEVERSION {numbers},0\nPRODUCTVERSION {numbers},0\nBEGIN\nBLOCK \"StringFileInfo\"\nBEGIN\nBLOCK \"040904b0\"\nBEGIN\nVALUE \"FileDescription\", \"Openshot\"\nVALUE \"ProductName\", \"Openshot\"\nVALUE \"FileVersion\", \"{version}\"\nVALUE \"ProductVersion\", \"{version}\"\nEND\nEND\nBLOCK \"VarFileInfo\"\nBEGIN\nVALUE \"Translation\", 0x409, 1200\nEND\nEND\n"
    );
    let out = PathBuf::from(std::env::var("OUT_DIR").expect("cargo sets it"));
    let (source, object) = (out.join("openshot.rc"), out.join("openshot.o"));
    std::fs::write(&source, script).expect("the build folder can be written to");
    // Run in OUT_DIR's terms: the tool splits paths with spaces.
    // mingw-w64 on Windows itself has the tool without the prefix.
    let windres = if cfg!(windows) { "windres" } else { "x86_64-w64-mingw32-windres" };
    let made = Command::new(windres).arg(&source).arg(&object).status();
    assert!(made.is_ok_and(|status| status.success()), "x86_64-w64-mingw32-windres is needed (mingw-w64)");
    println!("cargo:rustc-link-arg-bins={}", object.display());
    println!("cargo:rustc-link-arg=-Wl,-Bstatic,--start-group,-lstdc++,-lwinpthread,-lgcc_eh,-lgcc,-lmingwex,-lmingw32,-lmsvcrt,-lkernel32,--end-group,-Bdynamic");
}
