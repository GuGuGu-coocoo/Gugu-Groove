param([string]$ZigPath = $env:GUGU_GROOVE_ZIG)

$ErrorActionPreference = 'Stop'
$projectPath = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ZigPath)) {
    $command = Get-Command zig -ErrorAction SilentlyContinue
    if ($command) { $ZigPath = $command.Source }
}
if ([string]::IsNullOrWhiteSpace($ZigPath) -or -not (Test-Path -LiteralPath $ZigPath -PathType Leaf)) {
    throw 'Pass -ZigPath <path to zig.exe>, set GUGU_GROOVE_ZIG, or add Zig to PATH.'
}
$ZigPath = (Resolve-Path -LiteralPath $ZigPath).Path
$vendorDir = Join-Path $projectPath 'native\third_party\libspecbleach'
$outputDir = Join-Path $projectPath 'build\native-windows\denoiser'
$binDir = Join-Path $projectPath 'bin'
New-Item -ItemType Directory -Path $outputDir -Force | Out-Null
New-Item -ItemType Directory -Path $binDir -Force | Out-Null
$env:ZIG_GLOBAL_CACHE_DIR = Join-Path $outputDir 'zig-global-cache'
$env:ZIG_LOCAL_CACHE_DIR = Join-Path $outputDir 'zig-local-cache'
$includes = @('-I', (Join-Path $vendorDir 'include'), '-I', (Join-Path $vendorDir 'src'),
    '-I', (Join-Path $vendorDir 'thirdparty\pffft\include'), '-I', (Join-Path $vendorDir 'thirdparty\pffft\src'))
$flags = @('-target', 'x86_64-windows-gnu', '-O3', '-std=c17', '-DSPECBLEACH_EXPORTS', '-DPFFFT_STATIC_DEFINE', "-ffile-prefix-map=$projectPath=.")
$sources = @(Get-ChildItem -LiteralPath (Join-Path $vendorDir 'src') -Recurse -File -Filter '*.c' |
    Where-Object { $_.Name -ne 'nlm_filter_avx.c' } | Sort-Object FullName | ForEach-Object { $_.FullName })
$sources += (Join-Path $vendorDir 'thirdparty\pffft\src\pffft.c')
$sources += (Join-Path $vendorDir 'thirdparty\pffft\src\pffft_common.c')
$avxObject = Join-Path $outputDir 'nlm_filter_avx.o'
$dll = Join-Path $outputDir 'specbleach.dll'
$importLibrary = Join-Path $outputDir 'specbleach.lib'
& $ZigPath cc @flags @includes '-mavx' '-c' (Join-Path $vendorDir 'src\shared\denoiser_logic\processing\nlm_filter_avx.c') '-o' $avxObject
if ($LASTEXITCODE -ne 0) { throw "Denoiser AVX build failed with exit code $LASTEXITCODE" }
& $ZigPath cc @flags @includes '-shared' @sources $avxObject "-Wl,--out-implib,$importLibrary" '-o' $dll
if ($LASTEXITCODE -ne 0) { throw "Denoiser shared-library build failed with exit code $LASTEXITCODE" }
Copy-Item -LiteralPath $dll -Destination (Join-Path $binDir 'specbleach.dll') -Force
Write-Output "Denoiser library built: $(Join-Path $binDir 'specbleach.dll')"
Write-Output "Denoiser import library: $importLibrary"
