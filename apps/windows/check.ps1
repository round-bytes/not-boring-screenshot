# Starts the built app, captures the display twice and looks at what it kept.
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$app = (Get-ChildItem App/bin -Recurse -Filter NotBoringScreenshot.exe | Select-Object -First 1).FullName
$out = if ($env:CHECK_OUT) { $env:CHECK_OUT } else { [IO.Path]::GetTempPath() }
$history = "$env:LOCALAPPDATA/Not Boring Screenshot/history"
$before = @(Get-ChildItem $history -Recurse -Filter capture.png -ErrorAction SilentlyContinue).Count
$running = Start-Process $app -ArgumentList capture-display -PassThru
try {
    Start-Sleep 8
    if ($running.HasExited) { throw "The app ended with code $($running.ExitCode)" }
    $second = Start-Process $app -ArgumentList capture-display -PassThru -Wait
    if ($second.ExitCode -ne 0) { throw "A second start ended with code $($second.ExitCode)" }
    Start-Sleep 4
    $shots = @(Get-ChildItem $history -Recurse -Filter capture.png)
    if ($shots.Count - $before -ne 2) { throw "Expected 2 captures, found $($shots.Count - $before)" }
    Add-Type -AssemblyName System.Drawing, System.Windows.Forms
    $size = [Windows.Forms.Screen]::PrimaryScreen.Bounds.Size
    $picture = [Drawing.Bitmap]::new($size.Width, $size.Height)
    [Drawing.Graphics]::FromImage($picture).CopyFromScreen(0, 0, 0, 0, $size)
    $picture.Save("$out/desktop.png")
    Copy-Item $shots[-1].FullName "$out/capture.png"
    'Windows check passed'
} finally { if (-not $running.HasExited) { $running.Kill() } }
