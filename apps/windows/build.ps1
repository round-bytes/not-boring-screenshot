# Builds the Windows app: the Rust bridge, its C# bindings, then the app.
#   ./build.ps1                Debug for this PC
#   ./build.ps1 -Release -Platform ARM64
param([switch]$Release, [ValidateSet('x64', 'ARM64')][string]$Platform = 'x64')
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-Location $PSScriptRoot
$target = @{ x64 = 'x86_64-pc-windows-msvc'; ARM64 = 'aarch64-pc-windows-msvc' }[$Platform]
$profileName = if ($Release) { 'release' } else { 'debug' }
$bindgen = 'v0.12.1+v0.32.2'
if (-not (Get-Command uniffi-bindgen-cs -ErrorAction SilentlyContinue)) {
    cargo install uniffi-bindgen-cs --locked --git https://github.com/NordSecurity/uniffi-bindgen-cs --tag $bindgen
}
Push-Location bridge
cargo build --locked --target $target $(if ($Release) { '--release' })
$dll = "target/$target/$profileName/nbs_bridge.dll"
New-Item -ItemType Directory -Force ../Generated | Out-Null
uniffi-bindgen-cs --library $dll --config uniffi.toml --out-dir ../Generated
Copy-Item $dll ../Generated
Pop-Location
dotnet build App -c $(if ($Release) { 'Release' } else { 'Debug' }) -p:Platform=$Platform --nologo
