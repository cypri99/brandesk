$ErrorActionPreference = "Stop"
$data = if ($env:BRANDDESK_DATA) { $env:BRANDDESK_DATA } else { Join-Path $env:LOCALAPPDATA "BrandDesk" }
$venv = Join-Path $data "Clearcote"
if (Get-Command py -ErrorAction SilentlyContinue) {
    & py -3 -c "import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)"
    if ($LASTEXITCODE -ne 0) { throw "Python 3.11 or newer is required." }
    & py -3 -m venv $venv
} else {
    & python -c "import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)"
    if ($LASTEXITCODE -ne 0) { throw "Python 3.11 or newer is required." }
    & python -m venv $venv
}
$python = Join-Path $venv "Scripts\python.exe"
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $python)) { throw "Could not create the ClearCote Python environment." }
& $python -m pip install clearcote==0.73.2
if ($LASTEXITCODE -ne 0) { throw "ClearCote installation failed." }
$clearcote = Join-Path $venv "Scripts\clearcote.exe"
Write-Host "ClearCote is installed for BrandDesk. If you have a license, run:"
Write-Host "  & `"$clearcote`" login"
