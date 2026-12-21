param([switch]$Headset)
$ErrorActionPreference = 'Stop'
$reader = Join-Path $PSScriptRoot 'build\Release\JHVR.exe'
$fixture = Join-Path $PSScriptRoot 'build\中文 测试'
New-Item -ItemType Directory -Force $fixture | Out-Null
foreach ($n in 1,2,10) {
  Copy-Item "$PSScriptRoot\..\assets\icon\JHenTai.png" "$fixture\$n.png"
}
$report = & $reader --test "$fixture\2.png"
if ($LASTEXITCODE -ne 0 -or ($report -join ' ') -notmatch 'start=1 pages=3 1.png .* 2.png .* 10.png ') {
  throw "Unexpected directory order: $report"
}
$OutputEncoding = [Text.UTF8Encoding]::new($false)
$report = "$fixture\10.png","$fixture\1.png" | & $reader --test --stdin 1
if ($LASTEXITCODE -ne 0 -or ($report -join ' ') -notmatch 'start=1 pages=2 10.png .* 1.png ') {
  throw "Unexpected pipe order: $report"
}
Write-Output 'Page order and decode OK'
if ($Headset) {
  & $reader --smoke "$PSScriptRoot\..\assets\icon"
  if ($LASTEXITCODE -ne 0) { throw 'OpenXR smoke test failed' }
}
