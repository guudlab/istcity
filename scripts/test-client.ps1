# Run the Godot client test suite headless (GUT) on Windows.
# Usage: $env:GODOT="C:\Tools\Godot\Godot_v4.8-stable_win64_console.exe"; .\scripts\test-client.ps1 [-gselect=test_app_config]
$ErrorActionPreference = "Stop"
$godot = if ($env:GODOT) { $env:GODOT } else { "godot" }
$client = Join-Path $PSScriptRoot "..\client"
& $godot --headless --path $client --import | Out-Null
& $godot --headless --path $client -s addons/gut/gut_cmdln.gd @args
exit $LASTEXITCODE
