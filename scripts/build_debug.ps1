<#
.SYNOPSIS
 Builds a complete Windows Debug build of the randomizer into one folder (build/debug by default), the local
 counterpart of build_release.ps1: the window (with its Debug-only tabs), both launchers, the command line, the
 in-game overlay, the Archipelago client and world, and the libraries they load.

.DESCRIPTION
 Run it from anywhere; it works in the project folder (the one with project.json):

     powershell -ExecutionPolicy Bypass -File scripts\build_debug.ps1

 What it does, in order (each step is one of the project's own builds, so this script adds no build rules of its own):
   1. the programs, all in Debug (project.json: -O0, safety checks on, full debug info, a .pdb next to each):
        goggles_of_truth_rando.exe   the window (`debug`, with Archipelago and the Debug tab)
        goggles_launcher.exe         the splash launcher (`launcher`)
        console\goggles_launcher.exe the console launcher (`launcher-console`; same name, so a folder of its own)
        goggles_cli.exe              the command line (`cli`)
   2. the in-game overlay into <folder>\overlay (scripts/build_overlay.c3: goggles_overlay.dll, winmm.dll and the
      layer's manifest), which Install to game copies to the game. The overlay is the same build as the release's
      (project.json's `overlay` target has no Debug variant: it runs inside the game)
   3. Raven's library (raven.dll, the 0.3.1 one in vendor/raven.c3l) and the Archipelago client's libraries
      (goggles_archipelago.dll, APCpp.dll from vendor/archipelago.c3l) next to the programs (scripts/copy_raven_libs.c3),
      and into console\ for the console launcher
   4. the Archipelago world, <folder>\archipelago\goggles_of_truth.apworld (scripts/build_apworld.c3), from the world
      data the tests write (build/archipelago/world_data.json); skipped with a warning when that file isn't there
   5. with -RunTests, the test suite (`c3c test`, Debug; about 20 minutes)
   6. a check that every file above is in the folder, and that the libraries are the vendor's copies

 The files already in the folder from using it (settings, overlay settings, presets, mods, logs, saves, crash logs)
 are left alone.

.PARAMETER OutputFolder
 Where the build goes, relative to the project folder or absolute. Default: build\debug (project.json's own).

.PARAMETER RebuildArchipelagoLibraries
 Also rebuild goggles_archipelago.dll and APCpp.dll from source first (scripts/build_archipelago.c3, which needs CMake,
 Ninja and LLVM). Without it the prebuilt copies kept in vendor/archipelago.c3l are used. A rebuild changes those files
 in git.

.PARAMETER WorldData
 The world data for the .apworld, in place of build/archipelago/world_data.json (such as the one the window's
 Archipelago tab exports: <program folder>\archipelago\world_data.json).

.PARAMETER SkipOverlay
 Leave the in-game overlay out (it needs LLVM's clang++ and llvm-lib and Visual Studio's C++ tools).

.PARAMETER RunTests
 Run the whole test suite after building (before the check). The build still counts as failed when a test fails.

.NOTES
 Needs c3c 0.8.6 on the PATH; the overlay also needs clang++ and llvm-lib. Close the randomizer's window before
 building into the folder it runs from.
#>
[CmdletBinding()]
param(
    [string]$OutputFolder = "build\debug",
    [switch]$RebuildArchipelagoLibraries,
    [string]$WorldData = "",
    [switch]$SkipOverlay,
    [switch]$RunTests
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
    Write-Host "c3c isn't on the PATH (c3c 0.8.6 is needed)." -ForegroundColor Red
    exit 1
}
if (-not $SkipOverlay) {
    $MissingOverlayTools = @("clang++", "llvm-lib") | Where-Object { -not (Test-CommandOnPath $_) }
    if ($MissingOverlayTools) {
        Write-Host "The overlay needs $($MissingOverlayTools -join ' and ') on the PATH (LLVM). Install LLVM, or run with -SkipOverlay." -ForegroundColor Red
        exit 1
    }
}

$DebugFolder = if ([System.IO.Path]::IsPathRooted($OutputFolder)) { $OutputFolder } else { Join-Path $ProjectFolder $OutputFolder }
$DebugFolder = [System.IO.Path]::GetFullPath($DebugFolder)
# c3c and the build scripts take the folder with forward slashes, relative or not
$DebugFolderForTools = $DebugFolder -replace '\\', '/'
New-Item -ItemType Directory -Force $DebugFolder | Out-Null

# A program running from the folder keeps its .exe locked: the build would fail halfway.
$RunningFromFolder = Get-Process -ErrorAction SilentlyContinue | Where-Object {
    $_.Path -and $_.Path.StartsWith($DebugFolder, [System.StringComparison]::OrdinalIgnoreCase)
}
if ($RunningFromFolder) {
    Write-Host "These programs are running from $DebugFolder; close them first:" -ForegroundColor Red
    $RunningFromFolder | ForEach-Object { Write-Host "  $($_.ProcessName) (process $($_.Id))" }
    exit 1
}

Write-Host "Debug build into $DebugFolder"

# ------------------------------------------------------------------------------------------------------- steps

if ($RebuildArchipelagoLibraries) {
    Write-StepTitle "Archipelago client libraries from source"
    Invoke-BuildCommand "Archipelago client libraries (from source)" @("c3c", "compile-run", "--output-dir", "build", "scripts/build_archipelago.c3")
}

Write-StepTitle "Programs (Debug)"
Invoke-BuildCommand "window (goggles_of_truth_rando.exe)" @("c3c", "build", "debug", "--output-dir", $DebugFolderForTools)
Invoke-BuildCommand "splash launcher (goggles_launcher.exe)" @("c3c", "build", "launcher", "--output-dir", $DebugFolderForTools)
Invoke-BuildCommand "console launcher (console\goggles_launcher.exe)" @("c3c", "build", "launcher-console", "--output-dir", "$DebugFolderForTools/console")
Invoke-BuildCommand "command line (goggles_cli.exe)" @("c3c", "build", "cli", "--output-dir", $DebugFolderForTools)

if (-not $SkipOverlay) {
    Write-StepTitle "In-game overlay"
    Invoke-BuildCommand "in-game overlay (overlay\)" @("c3c", "compile-run", "--output-dir", "build", "scripts/build_overlay.c3", "--", $DebugFolderForTools)
}

Write-StepTitle "Raven and Archipelago libraries"
Invoke-BuildCommand "Raven and Archipelago libraries" @("c3c", "compile-run", "--output-dir", "build", "scripts/copy_raven_libs.c3", "--", $DebugFolderForTools, "$DebugFolderForTools/console")

Write-StepTitle "Archipelago world (.apworld)"
$WorldDataFile = if ($WorldData) { $WorldData } else { "build/archipelago/world_data.json" }
if (Test-Path $WorldDataFile) {
    Invoke-BuildCommand "Archipelago world (packed)" @("c3c", "compile-run", "-D", "GOGGLES_ARCHIPELAGO", "--output-dir", "build",
        "scripts/build_apworld.c3", "src/archipelago/apworld_package.c3", "--", $WorldDataFile)
    $DebugArchipelagoFolder = Join-Path $DebugFolder "archipelago"
    New-Item -ItemType Directory -Force $DebugArchipelagoFolder | Out-Null
    Copy-Item "build/archipelago/goggles_of_truth.apworld" $DebugArchipelagoFolder -Force
    $StepResults.Add("ok    Archipelago world copied to archipelago\")
} else {
    Write-Host "No world data at ${WorldDataFile}: the .apworld is skipped. Run the tests (c3c test, or -RunTests) to write it, or give -WorldData." -ForegroundColor Yellow
    $StepResults.Add("SKIP  Archipelago world (no world data)")
}

if ($RunTests) {
    Write-StepTitle "Tests (Debug)"
    # why: `c3c test` runs its program from build\debug (project.json's), which loads raven.dll from there; without
    # it the program stops at once and prints nothing
    $ProjectDebugFolder = [System.IO.Path]::GetFullPath((Join-Path $ProjectFolder "build\debug"))
    if ($DebugFolder -ne $ProjectDebugFolder) {
        Invoke-BuildCommand "Raven and Archipelago libraries for the tests (build\debug)" @("c3c", "compile-run", "--output-dir", "build", "scripts/copy_raven_libs.c3", "--", "build/debug")
    }
    Invoke-BuildCommand "tests (c3c test)" @("c3c", "test")
}

# ------------------------------------------------------------------------------------------------------ the check

Write-StepTitle "Check"
$ExpectedFiles = @(
    "goggles_of_truth_rando.exe", "goggles_launcher.exe", "console\goggles_launcher.exe", "goggles_cli.exe",
    "raven.dll", "goggles_archipelago.dll", "APCpp.dll"
)
if (-not $SkipOverlay) { $ExpectedFiles += @("overlay\goggles_overlay.dll", "overlay\winmm.dll", "overlay\goggles_overlay_layer.json") }
$MissingFiles = $ExpectedFiles | Where-Object { -not (Test-Path (Join-Path $DebugFolder $_)) }

$VendorLibraries = @{
    "raven.dll"               = "vendor\raven.c3l\linked-libs\windows-x64\raven.dll"
    "goggles_archipelago.dll" = "vendor\archipelago.c3l\linked-libs\windows-x64\goggles_archipelago.dll"
    "APCpp.dll"               = "vendor\archipelago.c3l\linked-libs\windows-x64\APCpp.dll"
}
$StaleLibraries = $VendorLibraries.Keys | Where-Object { -not (Test-SameFile (Join-Path $DebugFolder $_) (Join-Path $ProjectFolder $VendorLibraries[$_])) }

Write-Host ""
$StepResults | ForEach-Object { Write-Host "  $_" }
Write-Host ""
if ($MissingFiles) { Write-Host "Missing from the debug build: $($MissingFiles -join ', ')" -ForegroundColor Red }
if ($StaleLibraries) { Write-Host "Not the vendor's copy: $($StaleLibraries -join ', ')" -ForegroundColor Red }
if ($MissingFiles -or $StaleLibraries) { exit 1 }

Write-Host "Debug build ready in $DebugFolder" -ForegroundColor Green
exit 0
