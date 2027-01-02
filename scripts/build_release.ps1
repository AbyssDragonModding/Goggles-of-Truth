<#
.SYNOPSIS
 Builds a complete Windows release of the randomizer into one folder (build/release by default), ready to zip or to
 use: the window, both launchers, the command line, the in-game overlay, the Archipelago client and world, and the
 libraries they load.

.DESCRIPTION
 Run it from anywhere; it works in the project folder (the one with project.json):

     powershell -ExecutionPolicy Bypass -File scripts\build_release.ps1

 What it does, in order (each step is one of the project's own builds, so this script adds no build rules of its own):
   1. the programs, all in Release (project.json: -O3, no debug info):
        goggles_of_truth_rando.exe   the window (`release`, with Archipelago)
        goggles_launcher.exe         the splash launcher (`launcher-release`)
        console\goggles_launcher.exe the console launcher (`launcher-console-release`; same name, so a folder of its own)
        goggles_cli.exe              the command line (`cli-release`)
   2. the in-game overlay into <folder>\overlay (scripts/build_overlay.c3: goggles_overlay.dll, winmm.dll and the
      layer's manifest), which Install to game copies to the game
   3. Raven's library (raven.dll, the 0.3.1 one in vendor/raven.c3l) and the Archipelago client's libraries
      (goggles_archipelago.dll, APCpp.dll from vendor/archipelago.c3l) next to the programs (scripts/copy_raven_libs.c3),
      and into console\ for the console launcher
   4. the Archipelago world, <folder>\archipelago\goggles_of_truth.apworld (scripts/build_apworld.c3), from the world
      data the tests write (build/archipelago/world_data.json). When that file isn't there it is written first by the
      one test that makes it (world_data_test, which reads the extracted game); the world is skipped with a warning
      when the test can't (no extracted game on this PC, or on GitHub's builds, where it isn't tried)
   5. a check that every file above is in the folder, and that the libraries are the vendor's copies

 The player's own files already in the folder (settings, presets, mods, logs, saves) are left alone.

.PARAMETER OutputFolder
 Where the release goes, relative to the project folder or absolute. Default: build\release (project.json's own).

.PARAMETER RebuildArchipelagoLibraries
 Also rebuild goggles_archipelago.dll and APCpp.dll from source first (scripts/build_archipelago.c3, which needs CMake,
 Ninja and LLVM). Without it the prebuilt copies kept in vendor/archipelago.c3l are used. A rebuild changes those files
 in git.

.PARAMETER WorldData
 The world data for the .apworld, in place of build/archipelago/world_data.json (such as the one the window's
 Archipelago tab exports: <program folder>\archipelago\world_data.json).

.PARAMETER SkipOverlay
 Leave the in-game overlay out (it builds with c3c alone, but takes a while).

.NOTES
 Needs c3c 0.8.7 on the PATH. The programs and the overlay use the Visual
 C++ runtime (vcruntime140.dll, msvcp140.dll), which players get from Microsoft's Visual C++ Redistributable: it is
 checked for here, not copied. Close the randomizer's window before building into the folder it runs from.
#>
[CmdletBinding()]
param(
    [string]$OutputFolder = "build\release",
    [switch]$RebuildArchipelagoLibraries,
    [string]$WorldData = "",
    [switch]$SkipOverlay
)

$ErrorActionPreference = "Stop"
$ProjectFolder = Split-Path -Parent $PSScriptRoot
Set-Location $ProjectFolder

# ------------------------------------------------------------------------------------------------------ helpers

$StepResults = New-Object System.Collections.Generic.List[string]

function Write-StepTitle([string]$Title) {
    Write-Host ""
    Write-Host "==== $Title" -ForegroundColor Cyan
}

# Runs one native command with this console's output; stops the whole build when it fails.
function Invoke-BuildCommand([string]$Description, [string[]]$CommandLine) {
    Write-Host "> $($CommandLine -join ' ')" -ForegroundColor DarkGray
    & $CommandLine[0] $CommandLine[1..($CommandLine.Length - 1)]
    if ($LASTEXITCODE -ne 0) {
        Write-Host ""
        Write-Host "FAILED: $Description (exit code $LASTEXITCODE)" -ForegroundColor Red
        exit 1
    }
    $StepResults.Add("ok    $Description")
}

function Test-CommandOnPath([string]$Name) {
    return $null -ne (Get-Command $Name -ErrorAction SilentlyContinue)
}

# The same bytes? (to check the copied libraries are the vendor's)
function Test-SameFile([string]$First, [string]$Second) {
    if (-not (Test-Path $First) -or -not (Test-Path $Second)) { return $false }
    return (Get-FileHash $First).Hash -eq (Get-FileHash $Second).Hash
}

# ------------------------------------------------------------------------------------------------ before building

if (-not (Test-Path "project.json")) {
    Write-Host "Can't find project.json in $ProjectFolder." -ForegroundColor Red
    exit 1
}
if (-not (Test-CommandOnPath "c3c")) {
    Write-Host "c3c isn't on the PATH (c3c 0.8.7 is needed)." -ForegroundColor Red
    exit 1
}

$ReleaseFolder = if ([System.IO.Path]::IsPathRooted($OutputFolder)) { $OutputFolder } else { Join-Path $ProjectFolder $OutputFolder }
$ReleaseFolder = [System.IO.Path]::GetFullPath($ReleaseFolder)
# c3c and the build scripts take the folder with forward slashes, relative or not
$ReleaseFolderForTools = $ReleaseFolder -replace '\\', '/'
New-Item -ItemType Directory -Force $ReleaseFolder | Out-Null

# A program running from the folder keeps its .exe locked: the build would fail halfway.
$RunningFromFolder = Get-Process -ErrorAction SilentlyContinue | Where-Object {
    $_.Path -and $_.Path.StartsWith($ReleaseFolder, [System.StringComparison]::OrdinalIgnoreCase)
}
if ($RunningFromFolder) {
    Write-Host "These programs are running from $ReleaseFolder; close them first:" -ForegroundColor Red
    $RunningFromFolder | ForEach-Object { Write-Host "  $($_.ProcessName) (process $($_.Id))" }
    exit 1
}

Write-Host "Release build into $ReleaseFolder"

# ------------------------------------------------------------------------------------------------------- steps

if ($RebuildArchipelagoLibraries) {
    Write-StepTitle "Archipelago client libraries from source"
    Invoke-BuildCommand "Archipelago client libraries (from source)" @("c3c", "compile-run", "--output-dir", "build", "scripts/build_archipelago.c3")
}

Write-StepTitle "Programs (Release)"
Invoke-BuildCommand "window (goggles_of_truth_rando.exe)" @("c3c", "build", "release", "--output-dir", $ReleaseFolderForTools)
Invoke-BuildCommand "splash launcher (goggles_launcher.exe)" @("c3c", "build", "launcher-release", "--output-dir", $ReleaseFolderForTools)
Invoke-BuildCommand "console launcher (console\goggles_launcher.exe)" @("c3c", "build", "launcher-console-release", "--output-dir", "$ReleaseFolderForTools/console")
Invoke-BuildCommand "command line (goggles_cli.exe)" @("c3c", "build", "cli-release", "--output-dir", $ReleaseFolderForTools)

if (-not $SkipOverlay) {
    Write-StepTitle "In-game overlay"
    Invoke-BuildCommand "in-game overlay (overlay\)" @("c3c", "compile-run", "--output-dir", "build", "scripts/build_overlay.c3", "--", $ReleaseFolderForTools)
}

Write-StepTitle "Raven and Archipelago libraries"
Invoke-BuildCommand "Raven and Archipelago libraries" @("c3c", "compile-run", "--output-dir", "build", "scripts/copy_raven_libs.c3", "--", $ReleaseFolderForTools, "$ReleaseFolderForTools/console")

Write-StepTitle "Archipelago world (.apworld)"
$WorldDataFile = if ($WorldData) { $WorldData } else { "build/archipelago/world_data.json" }
if (-not $WorldData -and -not (Test-Path $WorldDataFile) -and -not $env:GITHUB_ACTIONS) {
    # the one test that writes it (it reads the extracted game, and skips without it)
    Invoke-BuildCommand "Archipelago world data (world_data_test)" @("c3c", "test", "--test-filter", "the_games_world_data_matches_the_logic")
}
if (Test-Path $WorldDataFile) {
    Invoke-BuildCommand "Archipelago world (packed)" @("c3c", "compile-run", "-D", "GOGGLES_ARCHIPELAGO", "--output-dir", "build",
        "scripts/build_apworld.c3", "src/archipelago/apworld_package.c3", "--", $WorldDataFile)
    $ReleaseArchipelagoFolder = Join-Path $ReleaseFolder "archipelago"
    New-Item -ItemType Directory -Force $ReleaseArchipelagoFolder | Out-Null
    Copy-Item "build/archipelago/goggles_of_truth.apworld" $ReleaseArchipelagoFolder -Force
    $StepResults.Add("ok    Archipelago world copied to archipelago\")
} else {
    Write-Host "No world data at ${WorldDataFile}: the .apworld is skipped. Run the tests (c3c test) to write it, or give -WorldData." -ForegroundColor Yellow
    $StepResults.Add("SKIP  Archipelago world (no world data)")
}

# ------------------------------------------------------------------------------------------------------ the check

Write-StepTitle "Check"
$ExpectedFiles = @(
    "goggles_of_truth_rando.exe", "goggles_launcher.exe", "console\goggles_launcher.exe", "goggles_cli.exe",
    "raven.dll", "goggles_archipelago.dll", "APCpp.dll"
)
if (-not $SkipOverlay) { $ExpectedFiles += @("overlay\goggles_overlay.dll", "overlay\winmm.dll", "overlay\goggles_overlay_layer.json") }
$MissingFiles = $ExpectedFiles | Where-Object { -not (Test-Path (Join-Path $ReleaseFolder $_)) }

$VendorLibraries = @{
    "raven.dll"               = "vendor\raven.c3l\linked-libs\windows-x64\raven.dll"
    "goggles_archipelago.dll" = "vendor\archipelago.c3l\linked-libs\windows-x64\goggles_archipelago.dll"
    "APCpp.dll"               = "vendor\archipelago.c3l\linked-libs\windows-x64\APCpp.dll"
}
$StaleLibraries = $VendorLibraries.Keys | Where-Object { -not (Test-SameFile (Join-Path $ReleaseFolder $_) (Join-Path $ProjectFolder $VendorLibraries[$_])) }

# The Visual C++ runtime comes from Microsoft's redistributable, not from this folder.
$MissingRuntime = @("vcruntime140.dll", "msvcp140.dll") | Where-Object { -not (Test-Path (Join-Path $env:WINDIR "System32\$_")) }

Write-Host ""
$StepResults | ForEach-Object { Write-Host "  $_" }
Write-Host ""
if ($MissingFiles) { Write-Host "Missing from the release: $($MissingFiles -join ', ')" -ForegroundColor Red }
if ($StaleLibraries) { Write-Host "Not the vendor's copy: $($StaleLibraries -join ', ')" -ForegroundColor Red }
if ($MissingRuntime) { Write-Host "This PC lacks $($MissingRuntime -join ', '): install the Visual C++ Redistributable (x64) to run the build." -ForegroundColor Yellow }
if ($MissingFiles -or $StaleLibraries) { exit 1 }

Write-Host "Release ready in $ReleaseFolder" -ForegroundColor Green
exit 0
