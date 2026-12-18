#!/bin/sh
set -eu
cd "$(dirname "$0")"
export BRANDDESK_TRANSFER_TEST=$(mktemp -d)
trap 'rm -rf "$BRANDDESK_TRANSFER_TEST"' EXIT
xcrun swiftc -parse-as-library Profiles.swift BrowserLauncher/BrowserLauncher.swift Bridge.swift Verify.swift -o verify
./verify
dotnet run --project Windows/Tests/Checks.csproj
./verify
python3 - <<'PY'
import os,json
from pathlib import Path
base=Path(os.environ['BRANDDESK_TRANSFER_TEST'])
mac=json.loads((base/'mac.json').read_bytes())
win=json.loads((base/'windows.json').read_bytes())
assert mac==win and set(mac)=={'format','profiles'}
assert all(set(p)=={'name','handle','color','destination','archived'} for p in mac['profiles'])
print("Round trip matched. Both files contain only version and five profile settings.")
PY
