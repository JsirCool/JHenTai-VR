param(
    [string]$Destination = (Join-Path $PSScriptRoot 'depth\da3.onnx')
)

$ErrorActionPreference = 'Stop'
$expectedHash = '0c1f9844c98e659bb11fb0f845e0324cb403fcf87ada177abb3073a5dc45e670'
$uri = 'https://huggingface.co/dathouzz/da3mono-large-onnx/resolve/main/da3mono_large_fp16_v3.onnx?download=true'
$fullPath = [IO.Path]::GetFullPath($Destination)
$directory = Split-Path -Parent $fullPath
New-Item -ItemType Directory -Force -Path $directory | Out-Null

if (Test-Path -LiteralPath $fullPath) {
    $current = (Get-FileHash -LiteralPath $fullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($current -eq $expectedHash) {
        Write-Output "DA3 model is already installed and verified at $fullPath"
        exit 0
    }
    throw "Existing model has an unexpected SHA-256. Move or remove it, then rerun. Path: $fullPath"
}

$partial = "$fullPath.download"
try {
    Write-Output 'Downloading the 671 MB DA3 Mono Large FP16 model...'
    Invoke-WebRequest -Uri $uri -OutFile $partial -UseBasicParsing
    $actualHash = (Get-FileHash -LiteralPath $partial -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualHash -ne $expectedHash) {
        throw "DA3 model checksum mismatch. Expected $expectedHash, got $actualHash"
    }
    Move-Item -LiteralPath $partial -Destination $fullPath
    Write-Output "Installed and verified $fullPath"
}
finally {
    if (Test-Path -LiteralPath $partial) {
        Remove-Item -LiteralPath $partial -Force
    }
}
