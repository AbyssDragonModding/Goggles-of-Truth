<#
.SYNOPSIS
 Cleans the build folder and builds the debug or release programs from scratch, as fast as this PC allows (Windows).

.DESCRIPTION
     powershell -ExecutionPolicy Bypass -File scripts\rebuild.ps1 release
     powershell -ExecutionPolicy Bypass -File scripts\rebuild.ps1 debug
     powershell -ExecutionPolicy Bypass -File scripts\rebuild.ps1 all

 What it does:
   1. Sets the player's own files aside (settings, presets, overlay settings, saves, mods, logs, Archipelago yaml files
      and last room) from build\debug and build\release.
   2. Deletes everything else in build\: the folder being rebuilt, the caches, the object files, the helper programs,
      the test runner. A finished folder of the other kind (build\release when rebuilding debug) is kept, so the
      overlay installed in the game keeps finding its files.
   3. Builds every program of that kind at the same time (each c3c build in its own process, with its own object
      folder): the window, both launchers, the command line, the in-game overlay, Raven's and the Archipelago
      client's libraries, and for release the Archipelago world (.apworld).
   4. Puts the player's files back, deletes what the build left behind (object files, helper programs, the world data
      and test runner the .apworld needed), and checks every program is there.

 Release is the same build as scripts\build_release.ps1 (project.json's release targets); debug uses the debug
 targets (bounds checks, the Test Seeds tab). Each build's output is kept in build\logs\<step>.log while it runs and
 printed when a step fails. Close the randomizer before rebuilding the folder it runs from.

.PARAMETER Mode
 debug, release, or all (both).

.PARAMETER SkipOverlay
 Leave the in-game overlay out.

.PARAMETER SkipApworld
 Release: leave the Archipelago world out (it needs the extracted game and builds the test runner for its world data).
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)][ValidateSet("debug", "release", "all")][string]$Mode = "release",
    [switch]$SkipOverlay,
    [switch]$SkipApworld
)

$ErrorActionPreference = "Stop"
$ProjectFolder = Split-Path -Parent $PSScriptRoot
Set-Location $ProjectFolder
$BuildFolder = Join-Path $ProjectFolder "build"
$Started = Get-Date

if (-not (Test-Path "project.json")) { Write-Host "Can't find project.json in $ProjectFolder." -ForegroundColor Red; exit 1 }
if (-not (Get-Command c3c -ErrorAction SilentlyContinue)) { Write-Host "c3c isn't on the PATH." -ForegroundColor Red; exit 1 }

$Kinds = if ($Mode -eq "all") { @("debug", "release") } else { @($Mode) }

# The player's own files in a program folder, kept across rebuilds (build_release.ps1 leaves the same ones alone),
# and checklist_locations.tsv: the game scan the window writes for the in-game overlay (gone, the overlay has no checks
# until the window is opened again), and the item icons and map pictures Scan Game took from the game (cache\item_icons,
# cache\map_images: the in-game overlay draws them; gone, its checks and map showed only names until the next scan).
$PlayerFiles = @("user_settings.toml", "custom_presets.toml", "overlay_settings.toml", "save_backups", "mods", "logs",
    "checklist_locations.tsv", "cache\item_icons", "cache\map_images",
    "archipelago\*.yaml", "archipelago\last_room.toml")

# A program running from build\ keeps its .exe locked: the clean would fail halfway.
$RunningFromBuild = Get-Process -ErrorAction SilentlyContinue | Where-Object {
    $_.Path -and $_.Path.StartsWith($BuildFolder + "\", [System.StringComparison]::OrdinalIgnoreCase)
}
if ($RunningFromBuild) {
    Write-Host "These programs are running from $BuildFolder; close them first:" -ForegroundColor Red
    $RunningFromBuild | ForEach-Object { Write-Host "  $($_.ProcessName) (process $($_.Id))" }
    exit 1
}

# ---------------------------------------------------------------------------------------------------- 1-2. clean

Write-Host "==== Clean build\ (rebuilding: $($Kinds -join ', '))" -ForegroundColor Cyan
$SetAside = Join-Path $BuildFolder ".player-files"
New-Item -ItemType Directory -Force $SetAside | Out-Null
foreach ($kind in $Kinds) {
    $programFolder = Join-Path $BuildFolder $kind
    if (-not (Test-Path $programFolder)) { continue }
    foreach ($pattern in $PlayerFiles) {
        foreach ($item in Get-Item (Join-Path $programFolder $pattern) -ErrorAction SilentlyContinue) {
            $relative = $item.FullName.Substring($programFolder.Length + 1)
            $target = Join-Path (Join-Path $SetAside $kind) $relative
            New-Item -ItemType Directory -Force (Split-Path -Parent $target) | Out-Null
            Move-Item -LiteralPath $item.FullName -Destination $target   # same drive: a rename, instant
        }
    }
}
# everything but the set-aside files and a finished folder of the kind not rebuilt
$Keep = @(".player-files") + (@("debug", "release") | Where-Object { $Kinds -notcontains $_ })
Get-ChildItem -LiteralPath $BuildFolder -Force | Where-Object { $Keep -notcontains $_.Name } |
    ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force }

# ---------------------------------------------------------------------------------------------------- 3. build

$LogFolder = Join-Path $BuildFolder "logs"
New-Item -ItemType Directory -Force $LogFolder | Out-Null

# One step: a c3c command line run in its own process, its output to build\logs\<name>.log.
function Start-BuildStep([string]$Name, [string[]]$Arguments) {
    $log = Join-Path $LogFolder "$Name.log"
    $quoted = $Arguments | ForEach-Object { if ($_ -match '\s') { "`"$_`"" } else { $_ } }
    $process = Start-Process -FilePath "c3c" -ArgumentList $quoted -NoNewWindow -PassThru `
        -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    $null = $process.Handle   # keeps the exit code readable after the process ends
    return [pscustomobject]@{ Name = $Name; Process = $process; Log = $log }
}

# Waits for every step; prints the log of each that failed. True when all succeeded.
function Wait-BuildSteps($Steps) {
    $allSucceeded = $true
    foreach ($step in $Steps) {
        $step.Process.WaitForExit()
        if ($step.Process.ExitCode -eq 0) {
            Write-Host ("  ok    {0}" -f $step.Name)
        } else {
            $allSucceeded = $false
            Write-Host ("  FAILED {0} (exit code {1}):" -f $step.Name, $step.Process.ExitCode) -ForegroundColor Red
            Get-Content $step.Log, "$($step.Log).err" -ErrorAction SilentlyContinue | Select-Object -Last 40 |
                ForEach-Object { Write-Host "    $_" }
        }
    }
    return $allSucceeded
}

$Steps = New-Object System.Collections.Generic.List[object]
$ObjectRoot = "build/obj"
foreach ($kind in $Kinds) {
    $folder = "build/$kind"
    $suffix = if ($kind -eq "release") { "-release" } else { "" }
    $windowTarget = $kind   # project.json: `debug` and `release` are the window's targets
    foreach ($program in @(
            @{ Name = "window"; Target = $windowTarget; Folder = $folder },
            @{ Name = "launcher"; Target = "launcher$suffix"; Folder = $folder },
            @{ Name = "console-launcher"; Target = "launcher-console$suffix"; Folder = "$folder/console" },
            @{ Name = "cli"; Target = "cli$suffix"; Folder = $folder })) {
        $Steps.Add((Start-BuildStep "$kind-$($program.Name)" @("build", $program.Target, "--output-dir", $program.Folder,
                    "--obj-out", "$ObjectRoot/$kind-$($program.Name)")))
    }
    $Steps.Add((Start-BuildStep "$kind-libraries" @("compile-run", "--output-dir", "build/tools/$kind-libraries",
                "--obj-out", "$ObjectRoot/$kind-libraries", "scripts/copy_raven_libs.c3", "--", $folder, "$folder/console")))
}
if (-not $SkipOverlay) {
    # one overlay build, copied into every folder rebuilt (it builds winmm and the overlay into build/overlay itself)
    $overlayFolders = $Kinds | ForEach-Object { "build/$_" }
    $Steps.Add((Start-BuildStep "overlay" (@("compile-run", "--output-dir", "build/tools/overlay", "--obj-out",
                    "$ObjectRoot/overlay-script", "scripts/build_overlay.c3", "--") + $overlayFolders)))
}
$BuildApworld = ($Kinds -contains "release") -and -not $SkipApworld
if ($BuildApworld) {
    # the world data comes from the one test that writes it (it reads the extracted game)
    $Steps.Add((Start-BuildStep "world-data" @("test", "--output-dir", "build/tools/testrun", "--obj-out",
                "$ObjectRoot/testrun", "--test-filter", "the_games_world_data_matches_the_logic")))
}

Write-Host "==== Build ($($Steps.Count) steps at once)" -ForegroundColor Cyan
$Succeeded = Wait-BuildSteps $Steps

if ($Succeeded -and $BuildApworld) {
    if (Test-Path "build/archipelago/world_data.json") {
        $apworld = Start-BuildStep "apworld" @("compile-run", "-D", "GOGGLES_ARCHIPELAGO", "--output-dir", "build/tools/apworld",
            "--obj-out", "$ObjectRoot/apworld", "scripts/build_apworld.c3", "src/archipelago/apworld_package.c3", "--",
            "build/archipelago/world_data.json")
        $Succeeded = Wait-BuildSteps @($apworld)
        if ($Succeeded) {
            New-Item -ItemType Directory -Force "build/release/archipelago" | Out-Null
            Copy-Item "build/archipelago/goggles_of_truth.apworld" "build/release/archipelago" -Force
        }
    } else {
        Write-Host "  SKIP  apworld: the world data test wrote nothing (no extracted game on this PC?)" -ForegroundColor Yellow
    }
}

# ------------------------------------------------------------------------------------------- 4. restore and tidy

foreach ($kind in $Kinds) {
    $from = Join-Path $SetAside $kind
    if (-not (Test-Path $from)) { continue }
    $programFolder = Join-Path $BuildFolder $kind
    foreach ($item in Get-ChildItem -LiteralPath $from -Recurse -File -Force) {
        $target = Join-Path $programFolder $item.FullName.Substring($from.Length + 1)
        New-Item -ItemType Directory -Force (Split-Path -Parent $target) | Out-Null
        Move-Item -LiteralPath $item.FullName -Destination $target -Force
    }
}
Remove-Item -LiteralPath $SetAside -Recurse -Force

if (-not $Succeeded) {
    Write-Host "Build failed; its logs are in build\logs." -ForegroundColor Red
    exit 1
}
# what the build left behind: only the program folders stay
foreach ($leftover in @("obj", "tools", "overlay", "archipelago", "logs")) {
    $path = Join-Path $BuildFolder $leftover
    if (Test-Path $path) { Remove-Item -LiteralPath $path -Recurse -Force }
}
Get-ChildItem -LiteralPath $BuildFolder -File -Force | Remove-Item -Force

# the check: every program of each kind rebuilt
$Expected = @("goggles_of_truth_rando.exe", "goggles_launcher.exe", "console\goggles_launcher.exe", "goggles_cli.exe",
    "raven.dll", "goggles_archipelago.dll", "APCpp.dll", "console\raven.dll")
if (-not $SkipOverlay) { $Expected += @("overlay\goggles_overlay.dll", "overlay\winmm.dll", "overlay\goggles_overlay_layer.json") }
$Missing = foreach ($kind in $Kinds) {
    $kindExpected = $Expected
    if ($kind -eq "release" -and $BuildApworld) { $kindExpected += "archipelago\goggles_of_truth.apworld" }
    $kindExpected | Where-Object { -not (Test-Path (Join-Path (Join-Path $BuildFolder $kind) $_)) } | ForEach-Object { "$kind\$_" }
}
if ($Missing) {
    Write-Host "Missing after the build: $($Missing -join ', ')" -ForegroundColor Red
    exit 1
}
$Seconds = [int]((Get-Date) - $Started).TotalSeconds
Write-Host ("Rebuilt {0} in {1}s: {2}" -f ($Kinds -join " and "), $Seconds, (($Kinds | ForEach-Object { "build\$_" }) -join ", ")) -ForegroundColor Green
exit 0
