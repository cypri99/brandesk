import Foundation

private struct Request: Decodable {
    let action: String
    let id: String
    let issued: Int64
}
private struct Summary: Encodable {
    let profile_id: String
    let name: String
    let handle: String
    let status: String
}

// Always build responses from display fields only.
private struct BrandDetails: Encodable {
    let profile_id, name, handle, status, destination: String
    let color: Int
    let archived: Bool
    let browser = "ClearCote"
}
extension Store {
    private var inbox: URL { root.appendingPathComponent("Bridge") }

    func prepareBridge() throws {
        try makeFolder(inbox)
        guard try inbox.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw Problem("Invalid local bridge folder.")
        }
    }

    private func execute(_ request: Request) async throws -> String {
        guard abs(Double(request.issued) - Date().timeIntervalSince1970) <= 8 else {
            throw Problem("Expired command.")
        }
        func status(_ b:Brand) -> String {
            b.archived ? "archived" : busy.contains(b.id) ? "busy" : b.pid == nil ? "closed" : "running"
        }
        if request.action == "list_brands" {
            let list = brands.map { b in
                Summary(profile_id:b.id.uuidString,name:b.name,handle:b.handle,status:status(b))
            }
            return String(decoding:try JSONEncoder().encode(list),as:UTF8.self)
        }
        guard let id=UUID(uuidString:request.id),
              let b=brands.first(where:{$0.id==id}) else { throw Problem("Unknown profile.") }
        if request.action == "get_brand" {
            let details=BrandDetails(profile_id:b.id.uuidString,name:b.name,handle:b.handle,status:status(b),
                                     destination:b.destination.rawValue,color:b.color,archived:b.archived)
            return String(decoding:try JSONEncoder().encode(details),as:UTF8.self)
        }
        guard !b.archived else { throw Problem("Restore this profile before opening it.") }
        guard !busy.contains(id) else {throw Problem("Profile is busy.")}
        let destination: Destination?
        switch request.action {
        case "open_brand": destination=nil
        case "open_login": destination = .login
        case "open_studio": destination = .studio
        case "open_tiktok": destination = .home
        default: throw Problem("Unsupported command.")
        }
        try await open(id, destination:destination)
        return "Requested ClearCote for profile "+id.uuidString+(destination == .login ? ". Complete sign-in in ClearCote.":".")
    }

    func pollBridge() async {
        guard !locked, !processingBridge else {return}
        processingBridge=true
        defer {processingBridge=false}
        let fm=FileManager.default
        guard let files=try? fm.contentsOfDirectory(at:inbox,includingPropertiesForKeys:nil) else {return}
        for url in files where url.lastPathComponent.range(of:"^[a-f0-9]{32}[.](request|response)$",options:.regularExpression) != nil {
            let attrs=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey])
            guard attrs?.isRegularFile==true, attrs?.isSymbolicLink != true else {continue}
            if url.pathExtension=="response" {
                if let date=attrs?.contentModificationDate, date.timeIntervalSinceNow < -60 {try? fm.removeItem(at:url)}
                continue
            }
            guard (attrs?.fileSize ?? 2049)<=2048, let data=try? Data(contentsOf:url),
                (try? fm.removeItem(at:url)) != nil else {continue}
            let result:[String:String]
            do {
                let req=try JSONDecoder().decode(Request.self,from:data)
                result=["text":try await execute(req)]
            } catch {result=["error":error.localizedDescription]}
            let response=url.deletingPathExtension().appendingPathExtension("response")
            try? JSONEncoder().encode(result).write(to:response,options:.atomic)
        }
    }
}
