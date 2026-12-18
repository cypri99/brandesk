using System;
using System.Diagnostics;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Runtime.CompilerServices;

namespace BrandDesk {
    static class BrowserLauncher {
        // Keep the flags and the process lifecycle in the same module.
        public static string Arguments(this Store store, Brand b) => "\""+store.Folder(b)+"\" "+b.Url+" "+b.Device;
        [DataContract] sealed class RuntimeInfo {
            [DataMember] public int browser_pid {get;set;}
            [DataMember] public int helper_pid {get;set;}
            [DataMember] public int port {get;set;}
            [DataMember] public string executable {get;set;}
        }
        [DataContract] public sealed class LocationInfo {
            [DataMember] public string country {get;set;}
            [DataMember] public string ip {get;set;}
            [DataMember] public string error {get;set;}
        }
        [DataContract] sealed class ProxyInfo {
            [DataMember] public string proxy {get;set;}
        }
        static readonly HttpClient Http=new HttpClient{Timeout=TimeSpan.FromSeconds(15)};
        delegate bool Callback(IntPtr handle,IntPtr data);
        [DllImport("user32.dll")] static extern bool EnumWindows(Callback callback,IntPtr data);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr handle);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr handle);
        [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr handle,int cmd);
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr handle);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr handle,out uint pid);
        [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr handle,StringBuilder name,int count);
        [DllImport("user32.dll",SetLastError=true)] static extern bool PostMessage(IntPtr handle,uint message,IntPtr w,IntPtr l);

        static string RuntimePath(string folder) => Path.Combine(folder,"clearcote-runtime.json");
        static string ErrorPath(string folder) => Path.Combine(folder,"clearcote-error.txt");
        static string ProxyPath(string folder) => Path.Combine(folder,"clearcote-proxy.json");
        public static LocationInfo Location(string folder) {
            try {
                var path=Path.Combine(folder,"clearcote-location.json");
                if(!File.Exists(path)) return null;
                using(var stream=File.OpenRead(path))
                    return (LocationInfo)new DataContractJsonSerializer(typeof(LocationInfo)).ReadObject(stream);
            } catch { return null; }
        }
        public static void SetProxy(string folder,string proxy) {
            Directory.CreateDirectory(folder);
            var path=ProxyPath(folder);var tmp=path+".tmp";
            try {
                using(var stream=new FileStream(tmp,FileMode.Create,FileAccess.Write,FileShare.None)) {
                    new DataContractJsonSerializer(typeof(ProxyInfo)).WriteObject(stream,
                        new ProxyInfo{proxy=proxy??""});stream.Flush(true);
                }
                if(File.Exists(path)) File.Replace(tmp,path,null); else File.Move(tmp,path);
            } finally {if(File.Exists(tmp)) File.Delete(tmp);}
        }
        static RuntimeInfo Runtime(string folder) {
            try {
                if(!File.Exists(RuntimePath(folder))) return null;
                using(var stream=File.OpenRead(RuntimePath(folder)))
                    return (RuntimeInfo)new DataContractJsonSerializer(typeof(RuntimeInfo)).ReadObject(stream);
            } catch { return null; }
        }
        static string SourceRoot([CallerFilePath] string path="") => Path.GetDirectoryName(Path.GetDirectoryName(path));
        static string Helper() {
            var configured=Environment.GetEnvironmentVariable("BRANDDESK_CLEARCOTE_HELPER");
            if(!string.IsNullOrEmpty(configured)) {
                if(File.Exists(configured)) return Path.GetFullPath(configured);
                throw new FileNotFoundException("BRANDDESK_CLEARCOTE_HELPER does not point to the ClearCote helper.");
            }
            var candidates=new[]{Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"clearcote_bridge.py"),
                Path.Combine(SourceRoot(),"BrowserLauncher","clearcote_bridge.py")};
            var path=candidates.FirstOrDefault(File.Exists);
            if(path==null) throw new FileNotFoundException("The ClearCote helper is missing. Reinstall BrandDesk.");
            return path;
        }
        static string Python() {
            var configured=Environment.GetEnvironmentVariable("BRANDDESK_CLEARCOTE_PYTHON");
            if(!string.IsNullOrEmpty(configured)) {
                if(File.Exists(configured)) return Path.GetFullPath(configured);
                throw new FileNotFoundException("BRANDDESK_CLEARCOTE_PYTHON does not point to a Python executable.");
            }
            var installed=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "BrandDesk","Clearcote","Scripts","python.exe");
            if(File.Exists(installed)) return installed;
            var development=Path.Combine(SourceRoot(),".venv","Scripts","python.exe");
            return File.Exists(development) ? development : "python.exe";
        }
        static string LaunchError(string folder) {
            try {
                var text=File.ReadAllText(ErrorPath(folder)).Trim();
                if(text.Length>0) return text;
            } catch { }
            return "ClearCote exited before its window was ready. Run setup-clearcote.ps1 and try again.";
        }
        // Never target a process by name or PID alone. Windows can recycle process IDs.
        public static bool Running(Brand b,string folder) {
            if(b.Pid<=0 || b.StartTicks<=0) return false;
            var state=Runtime(folder);
            if(state==null || state.browser_pid!=b.Pid || string.IsNullOrEmpty(state.executable)) return false;
            try {
                using(var p=Process.GetProcessById(b.Pid))
                    return !p.HasExited && p.StartTime.ToUniversalTime().Ticks==b.StartTicks &&
                        string.Equals(Path.GetFullPath(p.MainModule.FileName),Path.GetFullPath(state.executable),StringComparison.OrdinalIgnoreCase);
            } catch(ArgumentException){return false;}
              catch(InvalidOperationException){return false;}
              catch(System.ComponentModel.Win32Exception){return false;}
        }
        static bool Owns(IntPtr window, Brand b){
            GetWindowThreadProcessId(window,out uint pid);
            return pid==b.Pid;
        }
        static List<IntPtr> Windows(Brand b,string folder){
            var result=new List<IntPtr>();
            if(!Running(b,folder)) return result;
            EnumWindows((h,_)=>{
                if(IsWindowVisible(h) && Owns(h,b)){
                    var name=new StringBuilder(128);
                    GetClassName(h,name,name.Capacity);
                    if(name.ToString()=="Chrome_WidgetWin_1") result.Add(h);
                }
                return true;
            },IntPtr.Zero);
            return result;
        }
        public static bool Visible(Brand b,string folder) => Windows(b,folder).Count>0;
        static void Focus(Brand b,string folder){
            var hwnd=Windows(b,folder).FirstOrDefault();
            if(hwnd==IntPtr.Zero || !Owns(hwnd,b)) throw new InvalidOperationException("No ClearCote window is available for this profile.");
            if(IsIconic(hwnd)) ShowWindowAsync(hwnd,9);
            SetForegroundWindow(hwnd);
        }
        static void OpenPage(string folder,string page){
            var state=Runtime(folder);
            if(state==null) throw new InvalidOperationException("The ClearCote local control endpoint is unavailable. Reopen this profile.");
            try {
                using(var response=Http.PutAsync("http://127.0.0.1:"+state.port+"/json/new?"+Uri.EscapeDataString(page),null).GetAwaiter().GetResult())
                    if(!response.IsSuccessStatusCode)
                        throw new InvalidOperationException("ClearCote could not open the requested page.");
            } catch(HttpRequestException) {
                throw new InvalidOperationException("ClearCote could not open the requested page.");
            } catch(TaskCanceledException) {
                throw new InvalidOperationException("ClearCote could not open the requested page.");
            }
        }
        public static void Open(Store s,Brand b,bool newTab=false,int? destination=null){
            if(b.Archived) return;
            var page=b.Copy();
            if(destination.HasValue) page.Destination=destination.Value;
            if(!newTab && destination==null && Running(b,s.Folder(b))){Focus(b,s.Folder(b));return;}
            if(Running(b,s.Folder(b))){
                OpenPage(s.Folder(b),page.Url);Focus(b,s.Folder(b));return;
            }
            Directory.CreateDirectory(s.Folder(b));
            SetProxy(s.Folder(b),b.Proxy);
            foreach(var name in new[]{"clearcote-runtime.json","clearcote-error.txt","clearcote-helper.log"})
                try{File.Delete(Path.Combine(s.Folder(b),name));}catch(IOException){}
            var info=new ProcessStartInfo(Python(),"\""+Helper().Replace("\"","\\\"")+"\" "+s.Arguments(page)){
                UseShellExecute=false,CreateNoWindow=true
            };
            using(var child=Process.Start(info)){
                var deadline=DateTime.UtcNow.AddSeconds(180);
                while(DateTime.UtcNow<deadline){
                    var state=Runtime(s.Folder(b));
                    if(state!=null){
                        try {
                            using(var browser=Process.GetProcessById(state.browser_pid)){
                                b.Pid=browser.Id;b.StartTicks=browser.StartTime.ToUniversalTime().Ticks;
                                if(Running(b,s.Folder(b))){
                                    b.Last=DateTime.UtcNow.Ticks;s.Save(b);return;
                                }
                            }
                        } catch(ArgumentException) {}
                    }
                    if(child.HasExited) throw new InvalidOperationException(LaunchError(s.Folder(b)));
                    Thread.Sleep(250);
                }
                try{if(!child.HasExited) child.Kill();}catch(InvalidOperationException){}
            }
            throw new TimeoutException("ClearCote took too long to start. Check the installation, license and network.");
        }
        public static void Close(Store s,Brand b){
            foreach(var h in Windows(b,s.Folder(b)))
                if(Running(b,s.Folder(b)) && Owns(h,b) && !PostMessage(h,0x0010,IntPtr.Zero,IntPtr.Zero))
                    throw new InvalidOperationException("ClearCote refused the close request. Check that window for a prompt.");
        }
    }
}
