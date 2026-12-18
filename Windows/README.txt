BrandDesk for Windows
=====================

Requirements
Windows 10 or 11 with .NET Framework 4.8 or newer, Python 3.11 or newer and ClearCote.
This is a portable, unsigned desktop application. No administrator access needed.
Before opening BrandDesk, run this once from the extracted folder:

powershell -ExecutionPolicy Bypass -File .\setup-clearcote.ps1

It installs ClearCote 0.73.2 under %LOCALAPPDATA%\BrandDesk\Clearcote. If you
have a license, run the login command printed by setup. BrandDesk also accepts
CLEARCOTE_LICENSE_KEY. Sessions persist in each profile's existing browser folder.

1. Extract the ZIP into a local folder. Keep BrandDesk.exe and its .config together.
2. Double-click BrandDesk.exe.
3. Choose New profile. Enter your brand name, optional handle, device, start page and color.
4. Click Open, then sign in to the correct TikTok account directly in ClearCote.
   The handle shown on a card is a label. Verify your account before publishing.

Edit profile includes a Desktop/Android choice. Existing profiles default to
Desktop. Android uses ClearCote's best-effort mobile persona with a persistent
identity tied to the profile. Close and reopen the browser after changing it.
Cookies and site storage stay in the same profile folder.

Edit profile includes an optional proxy string: host:port:user:pass, host:port,
or an HTTP/HTTPS proxy URL. Saving a running profile changes its exit IP without
restarting the browser. The card shows the exit country flag and code, with the
IP in its tooltip. Blank uses the direct connection. Exports omit proxy settings.

Automatic updates check GitHub on launch and every six hours. Once an update is
verified and downloaded, close BrandDesk to install it and reopen automatically.

Focus brings a window to the front. Start page opens the selected destination
again. Close asks all ClearCote windows for that brand to close. Save drafts first.
ClearCote can keep background processes running after the last window closes.
Quitting BrandDesk leaves ClearCote windows open. Archive hides a closed profile.
Use Archived > Restore to bring it back.

Once a profile is closed, select Delete on its card and confirm. This removes
the BrandDesk entry and sends its local ClearCote folder to the Recycle Bin.
It leaves the TikTok account alone. Use Archive for in-app recovery instead.
If ClearCote is still in the background, open the profile and exit ClearCote from
its menu before deleting. There is no need to close unrelated browsers.

Profile settings and ClearCote data are stored in %LOCALAPPDATA%\BrandDesk.
Each PC has separate profiles. No cloud sync or transfer of TikTok sessions.
Treat the browser data folder as private. The app does not collect passwords.
ClearCote uses the profile's selected proxy or the direct system connection. No auto-posting.

For a first check, create two profiles with New tab as the start page. Open
both, restart BrandDesk, then close one using its card. The other should stay open.

Optional local MCP integration (Windows x64)
--------------------------------------------
Keep BrandDesk open. From PowerShell inside this extracted folder, if you
use Codex CLI, run:

codex mcp add branddesk -- (Resolve-Path .\BrandDesk-MCP.exe).Path

For other clients, choose stdio and use the full path to BrandDesk-MCP.exe
as the command with no arguments. Restart or refresh the client after setup.
Keep the folder in place. Only connect trusted clients on your own PC.

Use list_brands to find each profile_id. Tools open_brand, open_login,
open_studio and open_tiktok each take one profile_id. The client can see
brand labels and open pages for active profiles. It cannot read browser data,
enter passwords, delete profiles or post content. Finish login directly in
ClearCote. A successful request does not confirm account identity or login.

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
