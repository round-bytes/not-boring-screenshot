//! Hands the build Google's client for sign-in: from the environment, or from
//! the Mac app's git-ignored settings. Without one the app asks for it.

const GIVEN: &str = "../../macos/Config/Local.xcconfig";
const KEYS: [&str; 2] = ["NBS_GOOGLE_CLIENT_ID", "NBS_GOOGLE_CLIENT_SECRET"];

fn main() {
    println!("cargo:rerun-if-changed={GIVEN}");
    let file = std::fs::read_to_string(GIVEN).unwrap_or_default();
    let in_file = |key: &str| {
        let lines = file.lines().filter_map(|line| line.split_once('='));
        lines.map(|(name, value)| (name.trim(), value.trim())).find(|(name, value)| *name == key && !value.is_empty()).map(|(_, value)| value.to_string())
    };
    for key in KEYS {
        println!("cargo:rerun-if-env-changed={key}");
        if let Some(value) = std::env::var(key).ok().filter(|value| !value.is_empty()).or_else(|| in_file(key)) {
            println!("cargo:rustc-env={key}={value}");
        }
    }
    // See .cargo/config.toml.
    if std::env::var("TARGET").is_ok_and(|target| target == "x86_64-pc-windows-gnu") {
        println!("cargo:rustc-link-arg=-Wl,-Bstatic,--start-group,-lstdc++,-lwinpthread,-lgcc_eh,-lgcc,-lmingwex,-lmingw32,-lmsvcrt,-lkernel32,--end-group,-Bdynamic");
    }
    tauri_build::build()
}
