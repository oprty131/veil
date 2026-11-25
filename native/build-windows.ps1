param(
    [switch]$DebugBuild
)

$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
$manifest = Join-Path $PSScriptRoot "veil-core\Cargo.toml"
$target = "x86_64-pc-windows-msvc"
$profile = if ($DebugBuild) { "debug" } else { "release" }
$coreDir = Join-Path $repo "apps\windows\Veil.Windows\native"

if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) {
    throw "cargo was not found. Install Rust from https://rustup.rs first."
}

rustup target add $target | Out-Host
if ($DebugBuild) {
    cargo build --manifest-path $manifest --target $target
} else {
    cargo build --manifest-path $manifest --target $target --release
}

$source = Join-Path $PSScriptRoot "veil-core\target\$target\$profile\veil_core.dll"
if (-not (Test-Path $source)) { throw "The core build did not produce $source." }
New-Item -ItemType Directory -Force -Path $coreDir | Out-Null
Copy-Item $source (Join-Path $coreDir "veil_core.dll") -Force
$pdb = [System.IO.Path]::ChangeExtension($source, ".pdb")
if (Test-Path $pdb) { Copy-Item $pdb (Join-Path $coreDir "veil_core.pdb") -Force }

Write-Host ""
Write-Host "Copied veil_core.dll to $coreDir"
Write-Host "Build the app with: dotnet build apps\windows\Veil.Windows\Veil.Windows.csproj -c Release"
