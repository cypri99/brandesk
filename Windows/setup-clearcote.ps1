$ErrorActionPreference = "Stop"
$data = if ($env:BRANDDESK_DATA) { $env:BRANDDESK_DATA } else { Join-Path $env:LOCALAPPDATA "BrandDesk" }
$venv = Join-Path $data "Clearcote"
if (Get-Command py -ErrorAction SilentlyContinue) {
    & py -3.11 -m venv $venv
} else {
    & python -m venv $venv
}
$python = Join-Path $venv "Scripts\python.exe"
& $python -m pip install clearcote==0.73.2
Write-Host "ClearCote is installed for BrandDesk. If you have a license, run:"
Write-Host "  `"$python`" -m clearcote login"
