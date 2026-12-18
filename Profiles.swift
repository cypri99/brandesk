import SwiftUI

enum Destination: String, Codable, CaseIterable {
    case studio = "TikTok Studio", home = "TikTok", blank = "New tab", login = "TikTok login"
    var url: String {
        switch self {
        case .studio: return "https://www.tiktok.com/tiktokstudio"
        case .home: return "https://www.tiktok.com/"
        case .login: return "https://www.tiktok.com/login"
        case .blank: return "chrome://newtab/"
        }
    }
}
enum DeviceProfile: String, Codable, CaseIterable {
    case desktop, android
    var label: String { rawValue.capitalized }
}
struct Brand: Codable, Identifiable {
    var id = UUID()
    var name = ""
    var handle = ""
    var proxy = ""
    var proxyCountry = ""
    var proxyIP = ""
    var proxyLocationError = false
    var destination = Destination.studio
    var device = DeviceProfile.desktop
    var color = 0
    var last: Date?
    var pid: pid_t?
    var launched: Date?
    var archived = false
    var label: String { handle.isEmpty ? "No handle" : "@"+handle }
    var locationLabel: String {
        if proxyCountry.count==2 {
            let flag=proxyCountry.uppercased().unicodeScalars.compactMap { scalar -> UnicodeScalar? in
                guard let value=Unicode.Scalar(0x1F1E6+Int(scalar.value)-65) else { return nil }
                return UnicodeScalar(value)
            }
            return String(String.UnicodeScalarView(flag))+" "+proxyCountry.uppercased()
        }
        return proxyLocationError ? "Location unavailable" : "Locating IP…"
    }
}
extension Brand {
    private enum CodingKeys: String, CodingKey {
        case id,name,handle,proxy,proxyCountry,proxyIP,proxyLocationError,destination,device,color,last,pid,launched,archived
    }
    init(from decoder: Decoder) throws {
        let values=try decoder.container(keyedBy:CodingKeys.self)
        id=try values.decode(UUID.self,forKey:.id)
        name=try values.decode(String.self,forKey:.name)
        handle=try values.decode(String.self,forKey:.handle)
        proxy=try values.decodeIfPresent(String.self,forKey:.proxy) ?? ""
        proxyCountry=try values.decodeIfPresent(String.self,forKey:.proxyCountry) ?? ""
        proxyIP=try values.decodeIfPresent(String.self,forKey:.proxyIP) ?? ""
        proxyLocationError=try values.decodeIfPresent(Bool.self,forKey:.proxyLocationError) ?? false
        destination=try values.decode(Destination.self,forKey:.destination)
        device=try values.decodeIfPresent(DeviceProfile.self,forKey:.device) ?? .desktop
        color=try values.decode(Int.self,forKey:.color)
        last=try values.decodeIfPresent(Date.self,forKey:.last)
        pid=try values.decodeIfPresent(pid_t.self,forKey:.pid)
        launched=try values.decodeIfPresent(Date.self,forKey:.launched)
        archived=try values.decode(Bool.self,forKey:.archived)
    }
}
struct Problem: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

@MainActor final class Store: ObservableObject {
    @Published private(set) var brands: [Brand] = []
    @Published var error: String?
    @Published private(set) var busy = Set<UUID>()
    private(set) var locked = false
    var processingBridge=false
    let root: URL
    private var file: URL { root.appendingPathComponent("brands.json") }
    private let browserLauncher = BrowserLauncher()
    init(root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("BrandDesk")) {
        self.root = root
        do {
            try makeFolder(root)
            if FileManager.default.fileExists(atPath:file.path) {
                brands = try JSONDecoder().decode([Brand].self, from: Data(contentsOf:file))
                guard Set(brands.map(\.id)).count == brands.count else { throw Problem("Repeated profile ID") }
            }
        } catch {
            locked = true
            self.error = "Could not load profiles. Changes disabled to protect existing data. " + error.localizedDescription
        }
    }
    func makeFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at:url, withIntermediateDirectories:true, attributes:[.posixPermissions:0o700])
    }
    func folder(_ id: UUID) -> URL { root.appendingPathComponent("Browsers").appendingPathComponent(id.uuidString) }
    private func commit(_ list: [Brand]) throws {
        guard !locked else { throw Problem("Profile storage is unavailable.") }
        try JSONEncoder().encode(list).write(to:file, options:.atomic)
        brands = list
    }
    private func update(_ id: UUID, _ change: (inout Brand)->Void) throws {
        var list = brands
        guard let i = list.firstIndex(where: {$0.id == id}) else { throw Problem("Unknown profile.") }
        change(&list[i])
        try commit(list)
    }
    func save(_ input: Brand) throws {
        var b = input
        b.name = b.name.trimmingCharacters(in:.whitespacesAndNewlines)
        b.handle = b.handle.trimmingCharacters(in:.whitespacesAndNewlines).trimmingCharacters(in:CharacterSet(charactersIn:"@"))
        b.proxy = b.proxy.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (1...60).contains(b.name.count) else { throw Problem("Enter a brand name of 1–60 characters.") }
        guard b.handle.isEmpty || b.handle.range(of:"^[a-zA-Z0-9._]{1,24}$",options:.regularExpression) != nil else { throw Problem("Use a TikTok username without a URL.") }
        guard b.proxy.utf8.count<=2048, !b.proxy.contains(where:{$0=="\n" || $0=="\r"}) else { throw Problem("Enter one valid proxy string.") }
        guard !brands.contains(where: {$0.id != b.id && $0.name.localizedCaseInsensitiveCompare(b.name) == .orderedSame}) else { throw Problem("This name is already saved. Check archived profiles too.") }
        if brands.contains(where: {$0.id == b.id}) {
            try update(b.id) { $0.name=b.name; $0.handle=b.handle; $0.proxy=b.proxy; $0.color=b.color; $0.destination=b.destination; $0.device=b.device }
        } else {
            var fresh = Brand()
            fresh.id=b.id; fresh.name=b.name; fresh.handle=b.handle; fresh.proxy=b.proxy; fresh.color=b.color; fresh.destination=b.destination; fresh.device=b.device
            try commit(brands+[fresh])
        }
        if let saved=brands.first(where:{$0.id==b.id}), saved.pid != nil {
            try browserLauncher.setProxy(folder(b.id),saved.proxy)
        }
    }
    func delete(_ id: UUID, recycle: (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }) throws {
        guard let brand = brands.first(where: { $0.id == id }) else { throw Problem("Unknown profile.") }
        guard !busy.contains(id), brand.pid == nil else { throw Problem("Close this browser before deleting its profile.") }
        let directory = folder(id)
        let previous = brands
        let hasFolder = FileManager.default.fileExists(atPath: directory.path)
        if hasFolder {
            for url in [directory.deletingLastPathComponent(), directory] {
                let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
                guard values.isSymbolicLink != true, values.isDirectory == true else {
                    throw Problem("Unexpected browser folder. Deletion stopped.")
                }
            }
        }
        try commit(previous.filter { $0.id != id })
        guard hasFolder else { return }
        do {
            try recycle(directory)
        } catch {
            try commit(previous)
            throw error
        }
    }
    // Transfer only dashboard labels and preferences. Never serialize Brand here.
    private struct Transfer: Codable {
        struct Item: Codable {
            let name, handle: String
            let destination: Destination
            let device: DeviceProfile?
            let color: Int
            let archived: Bool
        }
        let format: String
        let profiles: [Item]
    }
    private static let format = "BrandDesk.settings.v1"
    func exportSettings(_ selected: UUID? = nil) throws -> Data {
        let items=brands.filter { selected == nil || selected == $0.id }.map {
            Transfer.Item(name:$0.name,handle:$0.handle,destination:$0.destination,device:$0.device,color:$0.color,archived:$0.archived)
        }
        guard !items.isEmpty else {throw Problem("There are no profiles to export.")}
        let output=try JSONEncoder().encode(Transfer(format:Self.format,profiles:items))
        guard output.count<=4194304 else {throw Problem("File too large. Export individual profiles.")}
        return output
    }
    func importSettings(_ bytes:Data) throws -> (added:Int,skipped:Int) {
        guard bytes.count<=4194304, let batch=try? JSONDecoder().decode(Transfer.self,from:bytes),
              batch.format==Self.format, !batch.profiles.isEmpty else { throw Problem("Choose a valid BrandDesk settings file up to 4 MB.") }
        var merged=brands
        var names=Set(brands.map{$0.name.lowercased()})
        for item in batch.profiles {
            let name=item.name.trimmingCharacters(in:.whitespacesAndNewlines)
            guard (1...60).contains(name.utf16.count), name.rangeOfCharacter(from:.controlCharacters)==nil,
                  (0..<8).contains(item.color), item.handle.range(of:#"\A[A-Za-z0-9._]{0,24}\z"#,options:.regularExpression) != nil else {
                throw Problem("Invalid profile settings. No profiles imported.")
            }
            if names.insert(name.lowercased()).inserted {
                merged.append(Brand(name:name,handle:item.handle,destination:item.destination,device:item.device ?? .desktop,color:item.color,archived:item.archived))
            }
        }
        let added=merged.count-brands.count
        if added>0 {try commit(merged)}
        return (added,batch.profiles.count-added)
    }
    func archive(_ id: UUID) {
        guard !busy.contains(id), let b=brands.first(where:{$0.id==id}), b.pid == nil else { return }
        do { try update(id) { $0.archived.toggle() } } catch { self.error=error.localizedDescription }
    }
    func refresh() {
        do {
            var list=brands
            var changed=false
            for i in list.indices {
                let directory=folder(list[i].id)
                if list[i].pid != nil && !busy.contains(list[i].id) && !browserLauncher.running(list[i],directory:directory) {
                    list[i].pid=nil;list[i].launched=nil;changed=true
                }
                if let location=browserLauncher.location(directory) {
                    let country=location.country.uppercased()
                    let validCountry=country.count==2 && country.allSatisfy{("A"..."Z").contains($0)}
                    let countryValue=validCountry ? country : ""
                    let ipValue=String(location.ip.prefix(64))
                    if list[i].proxyCountry != countryValue || list[i].proxyIP != ipValue || list[i].proxyLocationError != location.unavailable {
                        list[i].proxyCountry=countryValue;list[i].proxyIP=ipValue
                        list[i].proxyLocationError=location.unavailable;changed=true
                    }
                }
            }
            if changed { try commit(list) }
        } catch { self.error=error.localizedDescription }
    }
    func open(_ id: UUID, destination: Destination? = nil, newTab: Bool = false) async throws {
        guard !busy.contains(id), let b=brands.first(where:{$0.id==id}), !b.archived else { return }
        busy.insert(id)
        defer { busy.remove(id) }
        if let instance = try await browserLauncher.open(b, directory: folder(id), destination: destination, newTab: newTab) {
            do {
                try update(id) {
                    $0.pid=instance.pid
                    $0.launched=instance.launched
                    $0.last=Date()
                }
            } catch {
                // Maintain ownership even if saving metadata failed after ClearCote opened.
                if let index=brands.firstIndex(where:{$0.id==id}) {
                    brands[index].pid=instance.pid
                    brands[index].launched=instance.launched
                }
                throw error
            }
        }
    }
    func close(_ id: UUID) async throws {
        guard !busy.contains(id), let b=brands.first(where:{$0.id==id}) else {return}
        busy.insert(id)
        defer { busy.remove(id); refresh() }
        try await browserLauncher.close(b,directory:folder(id))
    }
}
