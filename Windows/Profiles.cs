using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Text.RegularExpressions;

namespace BrandDesk {
    [DataContract]
    public sealed class Brand {
        [DataMember] public Guid Id {get;set;} = Guid.NewGuid();
        [DataMember] public string Name {get;set;} = "";
        [DataMember] public string Handle {get;set;} = "";
        [DataMember] public string Proxy {get;set;} = "";
        [DataMember] public string ProxyCountry {get;set;} = "";
        [DataMember] public string ProxyIP {get;set;} = "";
        [DataMember] public bool ProxyLocationError {get;set;}
        [DataMember] public int Destination {get;set;}
        [DataMember] public string Device {get;set;} = "desktop";
        [DataMember] public int Color {get;set;}
        [DataMember] public bool Archived {get;set;}
        [DataMember] public int Pid {get;set;}
        [DataMember] public long StartTicks {get;set;}
        [DataMember] public long Last {get;set;}
        public static readonly string[] Pages={"TikTok Studio","TikTok","New tab","TikTok login"};
        public static readonly string[] Devices={"desktop","android"};
        public static readonly string[] DeviceLabels={"Desktop","Android"};
        static readonly string[] Links={"https://www.tiktok.com/tiktokstudio","https://www.tiktok.com/","chrome://newtab/","https://www.tiktok.com/login"};
        public static readonly string[] Colors={"#5746D9","#007F82","#BB346C","#BB5517","#2367BB","#9035B6","#394D9B","#207950"};
        public string Url => Links[Destination];
        public string Page => Pages[Destination];
        public string DeviceLabel => Device=="android" ? "Android" : "Desktop";
        public string Tint => Colors[Color];
        public string Label => Handle.Length==0 ? "No handle" : "@"+Handle;
        public string LocationLabel {
            get {
                var country=ProxyCountry??"";
                if(country.Length==2 && country.All(c=>c>='A'&&c<='Z'))
                    return string.Concat(char.ConvertFromUtf32(0x1F1E6+country[0]-'A'),char.ConvertFromUtf32(0x1F1E6+country[1]-'A'))+" "+country;
                return ProxyLocationError ? "Location unavailable" : "Locating IP…";
            }
        }
        public string Initials => string.Concat(Name.Split(new[]{' '},StringSplitOptions.RemoveEmptyEntries)
            .Take(2).Select(s=>System.Globalization.StringInfo.GetNextTextElement(s))).ToUpperInvariant();
        public string LastLabel => Last==0 ? "Never opened" : new DateTime(Last,DateTimeKind.Utc).ToLocalTime().ToString("MMM d, HH:mm");
        public Brand Copy() => (Brand)MemberwiseClone();
        public bool Matches(string text) => (Name+" "+Label).IndexOf(text.Trim(),StringComparison.OrdinalIgnoreCase)>=0;
        public void Validate(){
            Name=(Name??"").Trim();
            Handle=(Handle??"").Trim().TrimStart('@');
            Proxy=(Proxy??"").Trim();ProxyCountry=ProxyCountry??"";ProxyIP=ProxyIP??"";
            Device=string.IsNullOrEmpty(Device)?"desktop":Device;
            if(Id==Guid.Empty || Name.Length<1 || Name.Length>60 || Name.Any(char.IsControl))
                throw new InvalidDataException("Enter a brand name of 1–60 characters.");
            if(!Regex.IsMatch(Handle,@"\A[A-Za-z0-9._]{0,24}\z"))
                throw new InvalidDataException("Enter a TikTok handle without a URL.");
            if(Proxy.Length>2048 || Proxy.IndexOfAny(new[]{'\r','\n'})>=0)
                throw new InvalidDataException("Enter one valid proxy string.");
            if(Color<0 || Color>=Colors.Length || Destination<0 || Destination>=Pages.Length ||
               !Devices.Contains(Device) || Last<0 || Last>DateTime.MaxValue.Ticks || Pid<0 || (Archived && Pid!=0))
                throw new InvalidDataException("Invalid profile data.");
        }
    }
    public sealed class Store {
        readonly string root, path;
        readonly DataContractJsonSerializer codec=new DataContractJsonSerializer(typeof(List<Brand>));
        List<Brand> brands=new List<Brand>();
        public string Root => root;
        public IEnumerable<Brand> All => brands.Select(b=>b.Copy());
        public Store(string directory){
            root=directory;
            Directory.CreateDirectory(root);
            path=Path.Combine(root,"brands.json");
            if(File.Exists(path)) {
                using(var f=File.OpenRead(path)) brands=(List<Brand>)codec.ReadObject(f);
                Validate(brands);
            }
        }
        static void Validate(List<Brand> data){
            var ids=new HashSet<Guid>();
            var names=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if(data==null) throw new InvalidDataException("Profile list is missing.");
            foreach(var b in data){
                if(b==null) throw new InvalidDataException("Unreadable profile.");
                b.Validate();
                if(!ids.Add(b.Id) || !names.Add(b.Name))
                    throw new InvalidDataException("A profile with this name already exists. Check archived profiles too.");
            }
        }
        public string Folder(Brand b) => Path.Combine(root,"Browsers",b.Id.ToString("N"));
        public void Save(Brand brand){
            var next=All.ToList();
            var index=next.FindIndex(b=>b.Id==brand.Id);
            if(index<0) next.Add(brand.Copy()); else next[index]=brand.Copy();
            Commit(next);
        }
        // A separate, allowlisted schema keeps local browser and process data out of transfers.
        [DataContract] sealed class Transfer {
            [DataMember(IsRequired=true)] public string format;
            [DataMember(IsRequired=true)] public Item[] profiles;
        }
        [DataContract] sealed class Item {
            [DataMember(IsRequired=true)] public string name;
            [DataMember(IsRequired=true)] public string handle;
            [DataMember(IsRequired=true)] public string destination;
            [DataMember] public string device;
            [DataMember(IsRequired=true)] public int color;
            [DataMember(IsRequired=true)] public bool archived;
        }
        const string Format="BrandDesk.settings.v1";
        public byte[] ExportSettings(Guid? selected=null){
            var items=brands.Where(b=>!selected.HasValue || b.Id==selected.Value).Select(b=>new Item{
                name=b.Name,handle=b.Handle,destination=b.Page,device=b.Device,color=b.Color,archived=b.Archived
            }).ToArray();
            if(items.Length==0) throw new InvalidDataException("There are no profiles to export.");
            using(var stream=new MemoryStream()){
                new DataContractJsonSerializer(typeof(Transfer)).WriteObject(stream,new Transfer{format=Format,profiles=items});
                if(stream.Length>4194304) throw new InvalidDataException("File too large. Export individual profiles.");
                return stream.ToArray();
            }
        }
        public int ImportSettings(byte[] bytes,out int skipped){
            if(bytes.Length>4194304) throw new InvalidDataException("Choose a settings file up to 4 MB.");
            Transfer batch;
            using(var stream=new MemoryStream(bytes)) batch=(Transfer)new DataContractJsonSerializer(typeof(Transfer)).ReadObject(stream);
            if(batch==null || batch.format!=Format || batch.profiles==null || batch.profiles.Length==0)
                throw new InvalidDataException("Choose a valid BrandDesk settings file.");
            var next=All.ToList();
            var names=new HashSet<string>(next.Select(b=>b.Name),StringComparer.OrdinalIgnoreCase);
            foreach(var item in batch.profiles){
                if(item==null || item.handle==null) throw new InvalidDataException("Invalid profile settings.");
                var b=new Brand{Name=item.name,Handle=item.handle,Destination=Array.IndexOf(Brand.Pages,item.destination),
                    Device=string.IsNullOrEmpty(item.device)?"desktop":item.device,Color=item.color,Archived=item.archived};
                b.Validate();
                if(names.Add(b.Name)) next.Add(b);
            }
            int added=next.Count-brands.Count;
            skipped=batch.profiles.Length-added;
            if(added>0) Commit(next);
            return added;
        }
        public void Delete(Guid id, Action<string> recycle){
            var b=brands.SingleOrDefault(item=>item.Id==id);
            if(b==null) throw new InvalidDataException("Unknown profile.");
            if(b.Pid!=0) throw new InvalidDataException("Close this profile and wait for ClearCote to exit before deleting it.");
            var directory=Folder(b);
            bool hasFolder=Directory.Exists(directory);
            if(File.Exists(directory) || (hasFolder &&
                ((File.GetAttributes(directory) | File.GetAttributes(Path.GetDirectoryName(directory))) & FileAttributes.ReparsePoint)!=0))
                throw new InvalidDataException("Unexpected browser folder. Deletion stopped.");
            var previous=brands;
            Commit(previous.Where(item=>item.Id!=id).ToList());
            if(!hasFolder) return;
            try {
                recycle(directory);
            } catch {
                Commit(previous);
                throw;
            }
        }
        void Commit(List<Brand> next){
            Validate(next);
            string tmp=path+".tmp";
            try {
                using(var f=new FileStream(tmp,FileMode.Create,FileAccess.Write,FileShare.None)){
                    codec.WriteObject(f,next); f.Flush(true);
                }
                if(File.Exists(path)) File.Replace(tmp,path,path+".bak");
                else File.Move(tmp,path);
                brands=next;
            } finally { if(File.Exists(tmp)) File.Delete(tmp); }
        }
    }
}
