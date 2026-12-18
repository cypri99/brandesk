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
assert all(set(p)=={'name','handle','color','destination','device','archived'} for p in mac['profiles'])
assert [p['device'] for p in mac['profiles']]==['desktop','android','desktop','desktop']
print("Round trip matched. Both files contain only version and six profile settings.")

import importlib.util
spec=importlib.util.spec_from_file_location('clearcote_bridge','BrowserLauncher/clearcote_bridge.py')
bridge=importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)
folder=base/'01234567-89AB-CDEF-0123-456789ABCDEF'
desktop=bridge.launch_options(folder,'https://www.tiktok.com/','http://127.0.0.1:8080')
android=bridge.launch_options(folder,'https://www.tiktok.com/','http://127.0.0.1:8080','android')
assert desktop['profile']=='auto' and 'platform' not in desktop and 'fingerprint' not in desktop
assert '--window-size=1280,900' in desktop['args'] and '--force-device-scale-factor=1' in desktop['args']
assert android['platform']=='android' and 'profile' not in android
assert android['fingerprint']=='branddesk-01234567-89ab-cdef-0123-456789abcdef'
assert android['fingerprint']==bridge.launch_options(folder,'https://www.tiktok.com/','http://127.0.0.1:8080','android')['fingerprint']
assert android['fingerprint']!=bridge.launch_options(base/'another-profile','https://www.tiktok.com/','http://127.0.0.1:8080','android')['fingerprint']
assert not any(arg.startswith('--window-size=') or arg=='--force-device-scale-factor=1' for arg in android['args'])
assert android['user_data_dir']==str(folder) and android['args'][-1]=='https://www.tiktok.com/'
print('Desktop compatibility and persistent per-profile Android launch options passed.')
PY
