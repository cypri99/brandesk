import AppKit
@main struct Verify {
    @MainActor static func main() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("BrandDeskTest-"+UUID().uuidString)
        let s=Store(root:root)
        if let folder=ProcessInfo.processInfo.environment["BRANDDESK_TRANSFER_TEST"] {
            let directory=URL(fileURLWithPath:folder)
            let source=Store(root:root.appendingPathComponent("Source"))
            for (i,page) in Destination.allCases.enumerated() {
                let brand=Brand(name:"Café "+String(i),handle:"team_"+String(i),destination:page,device:i==1 ? .android : .desktop,color:i)
                try source.save(brand)
                if i==2 {source.archive(brand.id)}
            }
            let bytes=try source.exportSettings()
            try bytes.write(to:directory.appendingPathComponent("mac.json"))
            let incoming=directory.appendingPathComponent("windows.json")
            let data=FileManager.default.fileExists(atPath:incoming.path) ? try Data(contentsOf:incoming) : bytes
            let destination=Store(root:root.appendingPathComponent("Destination"))
            let first=try destination.importSettings(data)
            let second=try destination.importSettings(data)
            precondition(first.added==4 && second.added==0 && second.skipped==4)
            for (a,b) in zip(source.brands,destination.brands) {
                precondition(a.name==b.name && a.handle==b.handle && a.archived==b.archived && a.color==b.color && a.destination==b.destination && a.device==b.device)
                precondition(a.id != b.id && b.pid==nil && b.last==nil)
            }
            let single=try source.exportSettings(source.brands[0].id)
            let one=Store(root:root.appendingPathComponent("Single"))
            let result=try one.importSettings(single)
            precondition(result.added==1)
            print("Swift migration checks passed")
        }
        let a=Brand(name:"Test A",destination:.blank), b=Brand(name:"Test B",destination:.blank,device:.android)
        try s.save(a); try s.save(b)
        do { try s.save(Brand(name:"test A")); fatalError("duplicate") } catch is Problem {}
        s.archive(a.id)
        precondition(Store(root:root).brands.first?.archived==true)
        let android=Brand(name:"Android",device:.android)
        try s.save(android)
        precondition(Store(root:root).brands.last?.device == .android)
        s.archive(android.id)
        try s.delete(android.id){_ in}
        s.archive(a.id)
        print("Persistence, duplicate and archive checks passed")
        let extra=Brand(name:"Delete me")
        try s.save(extra)
        let data=s.folder(extra.id)
        try s.makeFolder(data)
        let file=data.appendingPathComponent("sample")
        try Data("test".utf8).write(to:file)
        s.archive(extra.id)
        do { try s.delete(extra.id){_ in throw Problem("Recycle failed")}; fatalError("failed recycle") } catch is Problem {}
        precondition(Store(root:root).brands.count==3)
        let trash=root.appendingPathComponent("TestTrash")
        try s.delete(extra.id){try FileManager.default.moveItem(at:$0,to:trash)}
        precondition(Store(root:root).brands.map(\.id)==[a.id,b.id] && FileManager.default.fileExists(atPath:trash.appendingPathComponent("sample").path))
        try s.save(extra)
        try s.delete(extra.id){_ in fatalError("Unexpected folder")}
        try s.prepareBridge()
        func bridge(_ action:String,_ id:UUID) async throws -> [String:String] {
            let token=UUID().uuidString.lowercased().replacingOccurrences(of:"-",with:"")
            let path=root.appendingPathComponent("Bridge/"+token)
            let payload:[String:Any]=["action":action,"id":id.uuidString,"issued":Int(Date().timeIntervalSince1970)]
            try JSONSerialization.data(withJSONObject:payload).write(to:path.appendingPathExtension("request"))
            await s.pollBridge()
            return try JSONDecoder().decode([String:String].self,from:Data(contentsOf:path.appendingPathExtension("response")))
        }
        let list=try await bridge("list_brands",a.id)
        precondition(list["text"]!.contains(a.id.uuidString))
        s.archive(a.id)
        let details=try await bridge("get_brand",a.id)
        let parsed=try JSONSerialization.jsonObject(with:Data(details["text"]!.utf8)) as! [String:Any]
        precondition(Set(parsed.keys)==Set(["profile_id","name","handle","color","destination","archived","status","browser"]))
        precondition(parsed["status"] as? String=="archived" && parsed["destination"] as? String=="New tab")
        let removed=try await bridge("get_brand",extra.id)
        precondition(removed["error"] != nil)
        let archivedExport=try s.exportSettings(a.id)
        let copy=Store(root:root.appendingPathComponent("ArchiveCopy"))
        _=try copy.importSettings(archivedExport)
        precondition(copy.brands.first?.archived==true)
        print("Read-only details, deleted ID rejection and archived export passed")
        let denied=try await bridge("open_login",a.id)
        precondition(denied["error"] != nil)
        s.archive(a.id)
        let invalid=try await bridge("delete",a.id)
        precondition(invalid["error"] != nil && s.brands.count==2)
        print("Profile removal, failure rollback, MCP listing and access checks passed")
        if !CommandLine.arguments.contains("--clearcote") && !CommandLine.arguments.contains("--chrome") { try FileManager.default.removeItem(at:root); return }
        print("Test folder",root.path)
        do {
            let opened=try await bridge("open_brand",a.id)
            guard opened["error"]==nil else { throw Problem(opened["error"] ?? "ClearCote open failed") }
            do { try s.delete(a.id){_ in fatalError("Live browser")}; fatalError("Deletion while open") } catch is Problem {}
            guard let firstPID=s.brands.first?.pid,
                  let browser=NSRunningApplication(processIdentifier:firstPID), !browser.isTerminated,
                  let executable=browser.executableURL else {
                throw Problem("The MCP open request did not return a ClearCote process.")
            }
            print("MCP open_brand launched "+executable.path)
            try await s.open(a.id,newTab:true)
            s.refresh()
            precondition(s.brands.first?.pid==firstPID)
            print("Opening the start page again retained the tracked browser.")
            try await s.open(b.id)
            let runtimeURL=s.folder(b.id).appendingPathComponent("clearcote-runtime.json")
            let runtime=try JSONSerialization.jsonObject(with:Data(contentsOf:runtimeURL)) as! [String:Any]
            let versionURL=URL(string:"http://127.0.0.1:\(runtime["port"] as! Int)/json/version")!
            let (versionData,_)=try await URLSession.shared.data(from:versionURL)
            let version=try JSONSerialization.jsonObject(with:versionData) as! [String:Any]
            let userAgent=version["User-Agent"] as? String ?? ""
            precondition(userAgent.contains("Android") && userAgent.contains("Mobile"))
            print("Android profile reported an Android mobile user agent")
            try await Task.sleep(nanoseconds:2_000_000_000)
            let restored=Store(root:root)
            restored.refresh()
            guard let first=restored.brands[0].pid, let second=restored.brands[1].pid, first != second else { throw Problem("Instances not restored") }
            try await restored.close(a.id)
            guard restored.brands[0].pid==nil, restored.brands[1].pid==second else {throw Problem("Close isolation failed")}
            try await restored.open(a.id)
            try await restored.close(a.id)
            try await restored.close(b.id)
            print("Launch, restore, close isolation and reopen checks passed")
            try FileManager.default.removeItem(at:root)
        } catch {
            try? await s.close(a.id); try? await s.close(b.id)
            print("Check failed:",error); exit(1)
        }
    }
}
