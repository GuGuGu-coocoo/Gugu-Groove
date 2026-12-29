param(
    [string]$ZigPath = $env:GUGU_GROOVE_ZIG,
    [ValidateSet('audio', 'backing', 'alignment')]
    [string[]]$Components = @('audio', 'backing', 'alignment')
)

$ErrorActionPreference = 'Stop'
$projectPath = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ZigPath)) {
    $zigCommand = Get-Command zig -ErrorAction SilentlyContinue
    if ($zigCommand) { $ZigPath = $zigCommand.Source }
}
if ([string]::IsNullOrWhiteSpace($ZigPath) -or -not (Test-Path -LiteralPath $ZigPath -PathType Leaf)) {
    throw 'Pass -ZigPath <path to zig.exe>, set GUGU_GROOVE_ZIG, or add Zig to PATH.'
}
$ZigPath = (Resolve-Path -LiteralPath $ZigPath).Path
$outputDir = Join-Path $projectPath 'build\native-windows'
$backingDir = Join-Path $projectPath 'build\backing-tools'
New-Item -ItemType Directory -Path $outputDir -Force | Out-Null
New-Item -ItemType Directory -Path $backingDir -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $projectPath 'bin') -Force | Out-Null
$env:ZIG_GLOBAL_CACHE_DIR = Join-Path $outputDir 'zig-global-cache'
$env:ZIG_LOCAL_CACHE_DIR = Join-Path $outputDir 'zig-local-cache'
$output = Join-Path $outputDir 'guitar-audio-engine.exe'
# Use the same x64 target as specbleach.dll, independent of the build host CPU.
$targetFlags = @('-target', 'x86_64-windows-gnu')
$sources = @(
    'native/Sources/DSP.c',
    'native/portable/technique_detector.c',
    'native/portable/causal_pitch_model.c',
    'native/portable/causal_pitch_tracker.c',
    'native/portable/guitar_attack_bank.c',
    'native/portable/score_point_tracker.c',
    'native/portable/acoustic_voicing.c',
    'native/portable/joint_dyad.c',
    'native/portable/fresh_dyad.c',
    'native/portable/treble_score.c',
    'native/portable/score_target_verifier.c',
    'native/portable/noise_gate.c',
    'native/portable/monitor_effects.c',
    'native/portable/monitor_runtime.c',
    'native/portable/onset_detector.c',
    'native/portable/low_legato_witness.c',
    'native/portable/phase_harmonic.c',
    'native/portable/bend_pair.c',
    'native/portable/polyphonic_witness.c',
    'native/portable/streaming_analyzer.c',
    'native/windows/wasapi_capture.c',
    'native/windows/wasapi_monitor.c',
    'native/windows/capture_worker.c',
    'native/windows/clock_fit.c',
    'native/windows/control_transport.c',
    'native/windows/recording_writer.c',
    'native/windows/input_server.c',
    'native/third_party/cjson/cJSON.c'
)

function Write-SourceStamp([string]$Path, [string[]]$Inputs) {
    $hasher = [Security.Cryptography.SHA256]::Create()
    try {
        foreach ($source in $Inputs) {
            $bytes = [IO.File]::ReadAllBytes((Join-Path $projectPath $source))
            $hasher.TransformBlock($bytes, 0, $bytes.Length, $bytes, 0) | Out-Null
        }
        $hasher.TransformFinalBlock([byte[]]@(), 0, 0) | Out-Null
        $signature = [BitConverter]::ToString($hasher.Hash).Replace('-', '').ToLowerInvariant()
        [IO.File]::WriteAllText($Path, "$signature`n", [Text.UTF8Encoding]::new($false))
    } finally {
        $hasher.Dispose()
    }
}

Push-Location $projectPath
try {
    if ($Components -contains 'audio') {
        & (Join-Path $PSScriptRoot 'build_denoiser_windows.ps1') -ZigPath $ZigPath
        $denoiserImport = Join-Path $outputDir 'denoiser\specbleach.lib'
        $env:ZIG_GLOBAL_CACHE_DIR = Join-Path $outputDir 'zig-global-cache'
        $env:ZIG_LOCAL_CACHE_DIR = Join-Path $outputDir 'zig-local-cache'
        & $ZigPath cc @targetFlags -std=c11 -O2 -Wall -Wextra -DGUGU_PORTABLE_DSP "-ffile-prefix-map=$projectPath=." @sources $denoiserImport -lws2_32 -lole32 -luuid -lavrt -lwinmm -o $output
        if ($LASTEXITCODE -ne 0) { throw "Windows audio engine build failed with exit code $LASTEXITCODE" }
        $installed = Join-Path $projectPath 'bin\guitar-audio-engine.exe'
        Copy-Item -LiteralPath $output -Destination $installed -Force
        Write-Output "Audio engine built: $installed"
    }

    if ($Components -contains 'backing') {
        $renderer = Join-Path $backingDir 'backing-render.exe'
        & $ZigPath cc @targetFlags -std=c11 -O2 tools/backing_render.c -o $renderer
        if ($LASTEXITCODE -ne 0) { throw "Backing renderer build failed with exit code $LASTEXITCODE" }
        Write-SourceStamp (Join-Path $backingDir 'source.sha256') @(
            'tools/backing_render.c', 'tools/vendor/tiny_soundfont/tsf.h', 'tools/vendor/tiny_soundfont/tml.h'
        )
    }

    if ($Components -contains 'alignment') {
        $alignment = Join-Path $backingDir 'alignment-features.exe'
        & $ZigPath cc @targetFlags -std=c11 -O2 tools/alignment_features.c -o $alignment
        if ($LASTEXITCODE -ne 0) { throw "Alignment features build failed with exit code $LASTEXITCODE" }
        Write-SourceStamp (Join-Path $backingDir 'alignment.sha256') @('tools/alignment_features.c')
    }
    [IO.File]::WriteAllText((Join-Path $backingDir 'zig-path.txt'), "$ZigPath`n", [Text.UTF8Encoding]::new($false))
    Write-Output "Backing tools built: $backingDir"
} finally {
    Pop-Location
}
