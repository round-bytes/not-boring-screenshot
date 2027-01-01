# Builds and starts the app, captures the display twice and looks at what it
# kept. CI runs this too. The two captures stay in this user's history.
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
if (Get-Process openshot -ErrorAction SilentlyContinue) { throw 'Quit Openshot first: a second copy hands its work to the first' }
$gnu = 'x86_64-pc-windows-gnu'
cargo build --locked --target $gnu
if ($LASTEXITCODE) { throw 'The app does not build' }
$target = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { 'target' }
$app = (Resolve-Path "$target/$gnu/debug/openshot.exe").Path
$out = if ($env:CHECK_OUT) { $env:CHECK_OUT } else { [IO.Path]::GetTempPath() }
$history = "$env:LOCALAPPDATA/com.roundbytes.openshot/history"
function Get-Shots { @(Get-ChildItem $history -Recurse -Filter capture.png -ErrorAction SilentlyContinue | Sort-Object FullName) }
$before = (Get-Shots).Count
$running = Start-Process $app -PassThru
try {
    Start-Sleep 4
    foreach ($count in 1, 2) {
        $second = Start-Process $app -ArgumentList capture-fullscreen -PassThru -Wait
        if ($second.ExitCode) { throw "A second start ended with code $($second.ExitCode)" }
        for ($i = 0; $i -lt 20 -and (Get-Shots).Count - $before -lt $count; $i++) { Start-Sleep -Milliseconds 500 }
        # The card comes after the file.
        Start-Sleep 2
    }
    if ($running.HasExited) { throw "The app ended with code $($running.ExitCode)" }
    $shots = Get-Shots
    if ($shots.Count - $before -ne 2) { throw "Expected 2 captures, found $($shots.Count - $before)" }
    Add-Type -AssemblyName System.Drawing, System.Windows.Forms
    $size = [Windows.Forms.Screen]::PrimaryScreen.Bounds.Size
    $capture = [Drawing.Image]::FromFile($shots[-1].FullName)
    $found = $capture.Size
    $capture.Dispose()
    if ($found -ne $size) { throw "The capture is $found, the screen $size" }
    $picture = [Drawing.Bitmap]::new($size.Width, $size.Height)
    [Drawing.Graphics]::FromImage($picture).CopyFromScreen(0, 0, 0, 0, $size)
    $picture.Save("$out/desktop.png")
    Copy-Item $shots[-1].FullName "$out/capture.png"
    'Windows check passed'
} finally { if (-not $running.HasExited) { $running.Kill() } }
