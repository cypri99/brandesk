using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net.Http;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;

namespace BrandDesk {
    static class AutoUpdate {
        [DataContract] sealed class Manifest {
            [DataMember] public int build {get;set;}
            [DataMember] public string version {get;set;}
            [DataMember] public string windows_sha256 {get;set;}
        }
        static readonly object Gate=new object();
        static readonly HttpClient Http=new HttpClient{Timeout=TimeSpan.FromSeconds(120)};
        static readonly string ManifestUrl="https://github.com/cypri99/brandesk/releases/download/latest/version.json";
        static readonly string ZipUrl="https://github.com/cypri99/brandesk/releases/download/latest/BrandDesk-Windows.zip";
        static readonly HashSet<string> Allowed=new HashSet<string>(StringComparer.OrdinalIgnoreCase){
            "BrandDesk.exe","BrandDesk.exe.config","BrandDesk-MCP.exe","BrandDesk.build",
            "clearcote_bridge.py","setup-clearcote.ps1","README.txt"
        };
        static bool checking,prepared;
        static DateTime nextCheck=DateTime.UtcNow;

        public static string VersionLabel {
            get {
                var version=System.Reflection.Assembly.GetExecutingAssembly().GetName().Version;
                return "Version "+(version==null?"1.2.2":version.ToString(3))+" (build "+CurrentBuild()+")";
            }
        }
        public static int CurrentBuild(string directory=null) {
            try {
                var path=Path.Combine(directory??AppDomain.CurrentDomain.BaseDirectory,"BrandDesk.build");
                return File.Exists(path) && int.TryParse(File.ReadAllText(path).Trim(),out var build) ? build : 5;
            } catch { return 5; }
        }
        public static async Task Check(Action<string> ready) {
            lock(Gate) {
                if(checking || prepared || DateTime.UtcNow<nextCheck) return;
                checking=true;nextCheck=DateTime.UtcNow.AddHours(6);
            }
            try {
                var message=await Prepare().ConfigureAwait(false);
                if(message!=null) {
                    lock(Gate) prepared=true;
                    ready(message);
                }
            } catch {
                lock(Gate) nextCheck=DateTime.UtcNow.AddHours(1);
            } finally {lock(Gate) checking=false;}
        }
        static async Task<byte[]> Download(string url,int limit) {
            using(var response=await Http.GetAsync(url).ConfigureAwait(false)) {
                response.EnsureSuccessStatusCode();
                var bytes=await response.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
                if(bytes.Length==0 || bytes.Length>limit) throw new InvalidDataException("Invalid update response.");
                return bytes;
            }
        }
        static string Hash(byte[] bytes) {
            using(var sha=SHA256.Create()) return string.Concat(sha.ComputeHash(bytes).Select(b=>b.ToString("x2")));
        }
        internal static void Extract(byte[] bytes,string destination,int expectedBuild) {
            Directory.CreateDirectory(destination);
            using(var archive=new ZipArchive(new MemoryStream(bytes),ZipArchiveMode.Read)) {
                foreach(var entry in archive.Entries) {
                    if(!Allowed.Contains(entry.FullName)) throw new InvalidDataException("Unexpected update file.");
                    var target=Path.GetFullPath(Path.Combine(destination,entry.FullName));
                    if(!target.StartsWith(Path.GetFullPath(destination)+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException("Unsafe update path.");
                    using(var input=entry.Open())
                    using(var output=new FileStream(target,FileMode.Create,FileAccess.Write,FileShare.None)) input.CopyTo(output);
                }
            }
            if(CurrentBuild(destination)!=expectedBuild || !File.Exists(Path.Combine(destination,"BrandDesk.exe")))
                throw new InvalidDataException("Incomplete update package.");
        }
        static string Base64(string value) => Convert.ToBase64String(Encoding.UTF8.GetBytes(value));
        static void StartInstaller(string staging,string target) {
            var log=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "BrandDesk","update-installer.log");
            var script="$source=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('"+Base64(staging)+"'));"
                +"$target=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('"+Base64(target)+"'));"
                +"$log=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('"+Base64(log)+"'));"
                +"try{"
                +"while(Get-Process -Id "+Process.GetCurrentProcess().Id+" -ErrorAction SilentlyContinue){Start-Sleep -Milliseconds 500};"
                +"$copied=$false;for($i=0;$i -lt 30;$i++){try{Copy-Item -Path (Join-Path $source '*') -Destination $target -Recurse -Force -ErrorAction Stop;"
                +"$copied=$true;break}catch{if($i -eq 29){throw};Start-Sleep -Seconds 1}};"
                +"if($copied){Start-Process -FilePath (Join-Path $target 'BrandDesk.exe') -WorkingDirectory $target -ErrorAction Stop};"
                +"Remove-Item -LiteralPath $source -Recurse -Force -ErrorAction SilentlyContinue"
                +"}catch{$message=(Get-Date -Format s)+' '+$_.Exception.Message;"
                +"New-Item -ItemType Directory -Path (Split-Path $log) -Force -ErrorAction SilentlyContinue|Out-Null;"
                +"Add-Content -LiteralPath $log -Value $message -ErrorAction SilentlyContinue}";
            var encoded=Convert.ToBase64String(Encoding.Unicode.GetBytes(script));
            Process.Start(new ProcessStartInfo("powershell.exe","-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -EncodedCommand "+encoded){
                UseShellExecute=false,CreateNoWindow=true
            });
        }
        static async Task<string> Prepare() {
            var manifestBytes=await Download(ManifestUrl,16384).ConfigureAwait(false);
            Manifest manifest;
            using(var stream=new MemoryStream(manifestBytes))
                manifest=(Manifest)new DataContractJsonSerializer(typeof(Manifest)).ReadObject(stream);
            if(manifest==null || manifest.build<=CurrentBuild() || string.IsNullOrEmpty(manifest.version) ||
               manifest.version.Length>40 || string.IsNullOrEmpty(manifest.windows_sha256) ||
               manifest.windows_sha256.Length!=64 || !manifest.windows_sha256.All(Uri.IsHexDigit)) return null;
            var archive=await Download(ZipUrl,100_000_000).ConfigureAwait(false);
            if(!string.Equals(Hash(archive),manifest.windows_sha256,StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Update checksum mismatch.");
            var staging=Path.Combine(Path.GetTempPath(),"BrandDeskUpdate-"+Guid.NewGuid().ToString("N"));
            try {
                Extract(archive,staging,manifest.build);
                StartInstaller(staging,AppDomain.CurrentDomain.BaseDirectory);
            } catch {
                try {if(Directory.Exists(staging)) Directory.Delete(staging,true);} catch { }
                throw;
            }
            return "BrandDesk "+manifest.version+" (build "+manifest.build+") downloaded. Restart now to install it?";
        }
    }
}
