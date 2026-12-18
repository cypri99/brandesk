#!/bin/zsh
set -eu
cd "${0:A:h}"
data="${BRANDDESK_DATA:-$HOME/Library/Application Support/BrandDesk}"
python="${PYTHON:-python3}"
"$python" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' || { print "Python 3.11 or newer is required."; exit 1 }
"$python" -m venv "$data/Clearcote"
"$data/Clearcote/bin/python" -m pip install clearcote==0.73.2
print "ClearCote is installed for BrandDesk. If you have a license, run:"
print "  \"$data/Clearcote/bin/clearcote\" login"
