using System;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Text;
using System.Collections.Generic;

namespace BrandDesk {
    sealed class Bridge {
        [DataContract] sealed class Request {
            [DataMember] public string action {get;set;}
            [DataMember] public string id {get;set;}
            [DataMember] public long issued {get;set;}
        }
        [DataContract] class Summary {
            [DataMember] public string profile_id {get;set;}
            [DataMember] public string name {get;set;}
            [DataMember] public string handle {get;set;}
            [DataMember] public string status {get;set;}
        }
        [DataContract] sealed class Details : Summary {
            [DataMember] public string destination {get;set;}
            [DataMember] public int color {get;set;}
            [DataMember] public bool archived {get;set;}
            [DataMember] public string browser {get;set;}
        }
        [DataContract] sealed class Response {
            [DataMember] public string text {get;set;}
            [DataMember] public string error {get;set;}
        }
        readonly string folder;
        readonly Store store;
        readonly Action<Brand,int?> open;
        readonly Func<Brand,string> status;
        public Bridge(string root, Store data, Action<Brand,int?> openPage,Func<Brand,string> getStatus){
            folder=Path.Combine(root,"Bridge");
            store=data;open=openPage;status=getStatus;
            Directory.CreateDirectory(folder);
            if((File.GetAttributes(folder)&FileAttributes.ReparsePoint)!=0) throw new IOException("Invalid local bridge folder.");
        }
        static byte[] Encode<T>(T obj){
            using(var stream=new MemoryStream()){
                new DataContractJsonSerializer(typeof(T)).WriteObject(stream,obj);
                return stream.ToArray();
            }
        }
        string Execute(Request r){
            if(r==null || Math.Abs((double)r.issued-DateTimeOffset.UtcNow.ToUnixTimeSeconds())>8)
                throw new InvalidDataException("Expired command.");
            if(r.action=="list_brands"){
                var summaries=store.All.Select(p=>new Summary{profile_id=p.Id.ToString(),name=p.Name,handle=p.Handle,
                    status=p.Archived?"archived":status(p)}).ToArray();
                return Encoding.UTF8.GetString(Encode(summaries));
            }
            if(!Guid.TryParseExact(r.id,"D",out var id)) throw new InvalidDataException("Invalid profile ID.");
            var b=store.All.SingleOrDefault(p=>p.Id==id);
            if(b==null) throw new InvalidDataException("Unknown profile.");
            if(r.action=="get_brand"){
                var details=new Details{profile_id=b.Id.ToString(),name=b.Name,handle=b.Handle,
                    status=b.Archived?"archived":status(b),destination=b.Page,color=b.Color,
                    archived=b.Archived,browser="ClearCote"};
                return Encoding.UTF8.GetString(Encode(details));
            }
            if(b.Archived) throw new InvalidDataException("Restore this profile before opening it.");
            int? destination;
            switch(r.action){
                case "open_brand":destination=null;break;
                case "open_login":destination=3;break;
                case "open_studio":destination=0;break;
                case "open_tiktok":destination=1;break;
                default:throw new InvalidDataException("Unsupported command.");
            }
            open(b,destination);
            return "Requested ClearCote for profile "+id+(destination==3?". Complete sign-in in ClearCote.":".");
        }
        public void Poll(){
            foreach(var path in Directory.GetFiles(folder)){
                var file=new FileInfo(path);
                if(!Guid.TryParseExact(Path.GetFileNameWithoutExtension(path),"N",out _) ||
                    !file.Exists || (file.Attributes&FileAttributes.ReparsePoint)!=0) continue;
                try {
                    if(file.Extension==".response" && file.LastWriteTimeUtc<DateTime.UtcNow.AddMinutes(-1)) file.Delete();
                    if(file.Extension!=".request" || file.Length>2048) continue;
                    var bytes=File.ReadAllBytes(path);
                    file.Delete();
                    var reply=new Response();
                    try {
                        using(var stream=new MemoryStream(bytes))
                            reply.text=Execute((Request)new DataContractJsonSerializer(typeof(Request)).ReadObject(stream));
                    } catch(Exception ex){reply.error=ex.Message;}
                    var tmp=path+".out";
                    File.WriteAllBytes(tmp,Encode(reply));
                    File.Move(tmp,Path.ChangeExtension(path,".response"));
                } catch(IOException){ /* The calling client may have closed or timed out. */ }
            }
        }
    }
}
