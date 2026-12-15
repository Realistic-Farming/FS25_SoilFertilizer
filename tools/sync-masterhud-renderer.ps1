param(
    [Parameter(Mandatory = $true)]
    [string]$MasterHudRoot
)

$ErrorActionPreference = 'Stop'
$sourcePath = Join-Path $MasterHudRoot 'src/OverlayRenderer.lua'
$targetPath = Join-Path $PSScriptRoot '..\src\ui\SoilHUDStyleRenderer.lua'
$sourcePath = [System.IO.Path]::GetFullPath($sourcePath)
$targetPath = [System.IO.Path]::GetFullPath($targetPath)

if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
    throw "MasterHUD renderer source is unavailable: $sourcePath"
}
if (-not (Test-Path -LiteralPath (Split-Path -Parent $targetPath) -PathType Container)) {
    throw "Soil HUD destination directory is unavailable: $(Split-Path -Parent $targetPath)"
}

$source = [System.IO.File]::ReadAllText($sourcePath)
$tailMarker = '-- BUILD 17:57 + ATTN 18:02 (hot-reload guide Part 2)'
$tailIndex = $source.IndexOf($tailMarker, [System.StringComparison]::Ordinal)
if ($tailIndex -lt 0) {
    throw 'MasterHUD hot-reload tail marker changed; review the source before synchronizing.'
}

# Soil packages this renderer under its own class name. The renderer body and
# style schema remain byte-for-byte aligned after this single class-name change.
$standalone = $source.Substring(0, $tailIndex).Replace('OverlayRenderer', 'SoilHUDStyleRenderer')
[System.IO.File]::WriteAllText($targetPath, $standalone, [System.Text.UTF8Encoding]::new($false))

Get-FileHash -LiteralPath $sourcePath -Algorithm SHA256
Get-FileHash -LiteralPath $targetPath -Algorithm SHA256
