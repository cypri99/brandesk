#!/bin/sh
set -eu
cd "$(dirname "$0")"
dotnet build BrandDesk.csproj -c Release
dotnet run --project Tests/Checks.csproj
(cd ../MCP && GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o BrandDesk-MCP.exe .)
out=../BrandDesk-Windows.zip
printf '%s\n' "${BRANDDESK_BUILD:-5}" > bin/Release/net48/BrandDesk.build
zip -j -q "$out" bin/Release/net48/BrandDesk.exe bin/Release/net48/BrandDesk.exe.config bin/Release/net48/BrandDesk.build bin/Release/net48/clearcote_bridge.py setup-clearcote.ps1 README.txt ../MCP/BrandDesk-MCP.exe
unzip -t "$out"
