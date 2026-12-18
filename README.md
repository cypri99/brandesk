# BrandDesk 1.3.0

Install ClearCote once with `./setup-clearcote.sh` (Python 3.11+). BrandDesk
uses ClearCote 0.73.2 and saves each profile's cookies and site storage in its
existing browser directory. To use a licensed build, follow the login command
printed by setup, or set `CLEARCOTE_LICENSE_KEY`. Set
`BRANDDESK_CLEARCOTE_VERSION` to pin a browser major; the default is `latest`.

macOS: run `./build.sh` (Swift command line tools and Go 1.23+).
Windows: see Windows/README.txt. Build the portable ZIP with
`./Windows/package.sh` using .NET SDK 8, Go 1.23+ and zip on macOS.

## Automatic updates
Pushes to `main` run `.github/workflows/release.yml`, which tests both apps and
publishes `BrandDesk-Mac.zip`, `BrandDesk-Windows.zip` and `version.json` under
the `latest` GitHub release. Apps check that release on launch and every six
hours, then verify the ZIP's SHA-256 hash before installing. macOS applies the
new app on the next BrandDesk restart. Windows stages the update and installs
and relaunches after BrandDesk closes. Browser profiles remain untouched.

Edit profile includes a Desktop/Android device choice. Existing profiles default
to Desktop. Android uses ClearCote's best-effort mobile persona with a stable
identity seed tied to the profile ID, including mobile touch, viewport and
hardware signals. Close and reopen the browser after changing device type.
Cookies and site storage remain in the same profile directory.

Each profile has an optional proxy string in Edit profile. Use
`host:port:user:pass`, `host:port`, or `http://user:pass@host:port` (HTTPS
proxy URLs are also accepted). Saving a running profile switches its new
connections to the new proxy without restarting ClearCote. The card shows a
country flag and country code from the current exit IP; hover for the IP.
Leave the field blank for a direct connection. Proxy settings stay on that
computer and are not included in profile exports.

Each new profile has its own ClearCote directory. Close a profile before
using Delete in the card menu (Mac) or on the card (Windows).
Delete removes the record and sends local browser data to the system
Trash or Recycle Bin. Archive instead for in-app recovery.

## MCP
Leave the dashboard window open. On macOS register the local stdio helper:

    codex mcp add branddesk -- "$HOME/Applications/BrandDesk.app/Contents/MacOS/branddesk-mcp"

Restart the client after registering. Run `codex mcp remove branddesk` to disconnect.
The helper uses short-lived requests under the current user's BrandDesk/Bridge
directory, without a listening network port. Only enable this in a trusted account.

Use list_brands for IDs and labels. Call open_brand with a profile_id to
launch or focus that brand. open_login, open_studio and open_tiktok open fixed pages
using the same ID. Sign in directly in ClearCote and verify the active TikTok
identity there. A label is not an authenticated account name. No password,
OTP, arbitrary URL, browser reading, deletion or publishing tools are exposed.

## Tests
    xcrun swiftc -parse-as-library Profiles.swift BrowserLauncher/BrowserLauncher.swift Bridge.swift Verify.swift -o verify
    ./verify --clearcote
    (cd MCP && go test ./...)
    dotnet run --project Windows/Tests/Checks.csproj

Use --clearcote to exercise two temporary ClearCote profiles on macOS.
Set BRANDDESK_CLEARCOTE_PYTHON when testing with an existing ClearCote venv.
The Windows storage tests run on .NET 8 without the Windows GUI.

Moving settings between computers
---------------------------------
Use Export all profiles in the sidebar, or Export on one card (Mac: … >
Export profile). Copy the JSON file to your other computer. In BrandDesk
1.2 or newer, choose Import profiles. Matching names, including archived
ones, are skipped. New profiles get new IDs. Refresh the MCP brand list.

Includes names, handles, colors, device types, start pages and archive flags. Treat the
file as private. It contains no browser data, cookies or sign-in tokens.
Open each imported profile and sign in directly in ClearCote.

BrandDesk 1.3.0
---------------
Use list_brands, then get_brand with a profile_id to look up a saved brand.
The response includes profile_id, name, handle, destination, color, archived,
status and browser. Archived entries can be read and exported individually
from the dashboard, but must be restored before launch. Removed IDs fail.
Dashboard and MCP open commands use the same ClearCote launch path on each OS.
The transfer format remains BrandDesk.settings.v1. Duplicate names are
skipped automatically. There is no overwrite action. Sign in on the new
device. No browser sessions, passwords or network settings are transferred.

## Launcher layout
BrowserLauncher/ contains the two native implementations. Each owns ClearCote
discovery, start-page launching, window focus, process identity checks and
close requests. Dashboard and MCP actions go through the same implementation
on each OS. Quitting the app leaves ClearCote windows running as before.

Run ./check-transfer.sh to check the Swift and .NET settings round trip.
Verification/ contains the recorded 1.2.1 baseline and 1.2.2 checks.
