using System;
using System.Linq;
using System.IO;
using System.IO.Compression;
using BrandDesk;
var root=Path.Combine(Path.GetTempPath(),"BrandDesk test "+Guid.NewGuid());
void Check(bool condition,string description) {
    if(!condition) throw new Exception(description);
    Console.WriteLine("PASS "+description);
}
void Invalid(Action act,string label) {
    try { act(); } catch(InvalidDataException) {Check(true,label);return;}
    throw new Exception(label);
}
try {
    var store=new Store(root);
    var transfer=Environment.GetEnvironmentVariable("BRANDDESK_TRANSFER_TEST");
    if(!string.IsNullOrEmpty(transfer)){
        var portable=new Store(Path.Combine(root,"Transfer"));
        var bytes=File.ReadAllBytes(Path.Combine(transfer,"mac.json"));
        Check(portable.ImportSettings(bytes,out var skipped)==4 && skipped==0,"Mac to Windows");
        Check(portable.All.Select(x=>x.Destination).SequenceEqual(new[]{0,1,2,3}) && portable.All.ElementAt(2).Archived,"pages and archive status");
        Check(portable.All.Select(x=>x.Device).SequenceEqual(new[]{"desktop","android","desktop","desktop"}),"device preferences");
        Check(portable.ImportSettings(bytes,out skipped)==0 && skipped==4,"skip duplicates");
        var legacySettings=System.Text.RegularExpressions.Regex.Replace(System.Text.Encoding.UTF8.GetString(bytes),",\"device\":\"(desktop|android)\"","");
        var legacy=new Store(Path.Combine(root,"LegacyTransfer"));
        Check(legacy.ImportSettings(System.Text.Encoding.UTF8.GetBytes(legacySettings),out _)==4 && legacy.All.All(x=>x.Device=="desktop"),"legacy exports default to Desktop");
        File.WriteAllBytes(Path.Combine(transfer,"windows.json"),portable.ExportSettings());
        var one=new Store(Path.Combine(root,"Single"));
        Check(one.ImportSettings(portable.ExportSettings(portable.All.First().Id),out skipped)==1,"single profile");
        var invalid=System.Text.Encoding.UTF8.GetBytes(System.Text.Encoding.UTF8.GetString(bytes).Replace("TikTok login","invalid"));
        Invalid(()=>one.ImportSettings(invalid,out _),"invalid destination rejected");
        Check(one.All.Count()==1,"failed import is atomic");
    }
    var a=new Brand{Name=" Studio A ",Handle="@team_a",Device="android",Color=3};
    var b=new Brand{Name="City Media",Destination=1};
    store.Save(a);store.Save(b);
    var again=new Store(root);
    Check(again.All.Count()==2,"two profiles persisted");
    a=again.All.First();b=again.All.Last();
    Check(a.Name=="Studio A" && a.Handle=="team_a" && a.Initials=="SA","labels");
    Check(a.Matches("@TEAm") && b.Matches("media"),"search");
    Check(again.Folder(a)!=again.Folder(b),"distinct folders");
    Check(a.Device=="android" && b.Device=="desktop" && new Brand().Device=="desktop","Android persistence and desktop default");
    Check(again.Arguments(a).Contains("\""+again.Folder(a)+"\"") && again.Arguments(a).EndsWith("https://www.tiktok.com/tiktokstudio android"),"spaces in folder, Studio URL and Android launch option");
    var updateBytes=new MemoryStream();
    using(var archive=new ZipArchive(updateBytes,ZipArchiveMode.Create,true)) {
        void Entry(string name,string value){using(var writer=new StreamWriter(archive.CreateEntry(name).Open()))writer.Write(value);}
        Entry("BrandDesk.exe","test executable");Entry("BrandDesk.build","123");
    }
    var updateFolder=Path.Combine(root,"Update");
    AutoUpdate.Extract(updateBytes.ToArray(),updateFolder,123);
    Check(AutoUpdate.CurrentBuild(updateFolder)==123,"verified update extraction and build");
    var unsafeBytes=new MemoryStream();
    using(var archive=new ZipArchive(unsafeBytes,ZipArchiveMode.Create,true))
        archive.CreateEntry("../outside.txt");
    Invalid(()=>AutoUpdate.Extract(unsafeBytes.ToArray(),Path.Combine(root,"Unsafe"),124),"update traversal rejected");
    var proxyFolder=Path.Combine(root,"Proxy");
    BrowserLauncher.SetProxy(proxyFolder,"proxy.local:8080:user:pass");
    using(var proxyJson=System.Text.Json.JsonDocument.Parse(File.ReadAllText(Path.Combine(proxyFolder,"clearcote-proxy.json"))))
        Check(proxyJson.RootElement.GetProperty("proxy").GetString()=="proxy.local:8080:user:pass","Windows proxy JSON matches helper contract");
    var folder=again.Folder(a);
    a.Name="Café studio";a.Destination=2;a.Proxy="proxy.local:8080:user:pass";again.Save(a);
    Check(new Store(root).All.First().Url=="chrome://newtab/" && new Store(root).All.First().Proxy==a.Proxy && folder==again.Folder(a),"edit preserves browser identity and proxy");
    a.Archived=true;again.Save(a);
    Check(new Store(root).All.First().Archived,"archive");
    Invalid(()=>again.Save(new Brand{Name="CAFÉ STUDIO"}),"duplicate archived name");
    Invalid(()=>again.Save(new Brand{Name=" "}),"empty name");
    Invalid(()=>again.Save(new Brand{Name="New",Handle="a b"}),"invalid handle");
    a.Archived=false;a.Pid=765;a.StartTicks=DateTime.UtcNow.Ticks;again.Save(a);
    Check(new Store(root).All.First().StartTicks==a.StartTicks,"restore and process timestamp");
    Check(File.Exists(Path.Combine(root,"brands.json.bak")),"previous version preserved");
    Invalid(()=>again.Delete(a.Id,d=>throw new Exception("live browser")),"running profile protected");
    var dir=again.Folder(b);
    Directory.CreateDirectory(dir);
    b.Archived=true;again.Save(b);
    try{again.Delete(b.Id,d=>throw new IOException("busy"));throw new Exception("expected recycle error");}catch(IOException){}
    Check(new Store(root).All.Count()==2 && Directory.Exists(dir),"restore list when recycle fails");
    var pages=new System.Collections.Generic.List<int?>();
    var bridge=new Bridge(root,again,(p,page)=>{if(p.Id!=a.Id)throw new Exception("Wrong target");pages.Add(page);},p=>"running");
    string Command(string op,Guid id,long age=0){
        var file=Path.Combine(root,"Bridge",Guid.NewGuid().ToString("N"));
        File.WriteAllText(file+".request",System.Text.Json.JsonSerializer.Serialize(new{action=op,id=id.ToString(),issued=DateTimeOffset.UtcNow.ToUnixTimeSeconds()-age}));
        bridge.Poll();
        using var doc=System.Text.Json.JsonDocument.Parse(File.ReadAllText(file+".response"));
        var res=doc.RootElement;
        return res.GetProperty("text").GetString()??"ERROR "+res.GetProperty("error").GetString();
    }
    Check(Command("list_brands",a.Id).Contains(b.Id.ToString()),"MCP list");
    using(var doc=System.Text.Json.JsonDocument.Parse(Command("get_brand",b.Id))){
        var details=doc.RootElement;
        Check(details.GetProperty("status").GetString()=="archived" && details.GetProperty("destination").GetString()=="TikTok"
            && pages.Count==0,"read archived profile without launching");
        Check(details.EnumerateObject().Select(k=>k.Name).OrderBy(k=>k).SequenceEqual(
            new[]{"archived","browser","color","destination","handle","name","profile_id","status"}),"MCP details field allowlist");
    }
    var archivedCopy=new Store(Path.Combine(root,"archived-copy"));
    Check(archivedCopy.ImportSettings(again.ExportSettings(b.Id),out _)==1 && archivedCopy.All.Single().Archived,"single archived profile export");
    Check(Command("open_login",a.Id).Contains("ClearCote") && pages.Single()==3,"login routed to requested profile");
    Check(Command("open_login",b.Id).StartsWith("ERROR") && Command("open_login",a.Id,30).StartsWith("ERROR") && Command("delete",a.Id).StartsWith("ERROR") && pages.Count==1,"archived, expired and unsupported requests blocked");
    var trash=Path.Combine(root,"TestTrash");
    again.Delete(b.Id,d=>Directory.Move(d,trash));
    Check(new Store(root).All.Single().Id==a.Id && Directory.Exists(trash),"archived deletion preserves other profile");
    Check(Command("get_brand",b.Id).StartsWith("ERROR"),"deleted ID unavailable");
    b.Archived=false; again.Save(b);again.Delete(b.Id,d=>throw new Exception("Unexpected folder"));
    Check(new Store(root).All.Count()==1,"delete unopened profile");
    var f=Path.Combine(root,"brands.json");
    File.WriteAllText(f,"invalid data");
    try {new Store(root);throw new Exception("corrupt data not rejected");}
    catch(System.Runtime.Serialization.SerializationException){ Check(File.ReadAllText(f)=="invalid data","corrupt storage protected"); }
}finally {if(Directory.Exists(root)) Directory.Delete(root,true);}
