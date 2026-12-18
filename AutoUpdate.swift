import AppKit
import Combine
import CryptoKit

@MainActor final class AutoUpdater: ObservableObject {
    @Published var notice: String?
    private struct Manifest: Decodable {
        let build: Int
        let version: String
        let mac_sha256: String
    }
    private let manifestURL=URL(string:"https://github.com/cypri99/brandesk/releases/download/latest/version.json")!
    private let zipURL=URL(string:"https://github.com/cypri99/brandesk/releases/download/latest/BrandDesk-Mac.zip")!
    private var checking=false
    private var lastAttempt=Date.distantPast

    var currentBuild: Int {
        (Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String).flatMap(Int.init) ?? 5
    }
    var versionLabel: String {
        let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.3.0"
        return "Version \(version) (build \(currentBuild))"
    }
    func check() {
        guard !checking, Date().timeIntervalSince(lastAttempt)>=21_600 else { return }
        checking=true
        lastAttempt=Date()
        Task {
            do { try await downloadAndInstall() }
            catch { lastAttempt=Date().addingTimeInterval(-18_000) }
            checking=false
        }
    }
    private func data(_ url: URL, limit: Int) async throws -> Data {
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:120)
        request.setValue("BrandDesk-Updater/\(currentBuild)",forHTTPHeaderField:"User-Agent")
        let (bytes,response)=try await URLSession.shared.data(for:request)
        guard let http=response as? HTTPURLResponse, http.statusCode==200, bytes.count<=limit else {
            throw Problem("The update server returned an invalid response.")
        }
        return bytes
    }
    private func run(_ executable: String, _ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let task=Process()
            task.executableURL=URL(fileURLWithPath:executable)
            task.arguments=arguments
            task.terminationHandler={process in
                if process.terminationStatus==0 { continuation.resume() }
                else { continuation.resume(throwing:Problem("The update package could not be verified.")) }
            }
            do { try task.run() }
            catch { continuation.resume(throwing:error) }
        }
    }
    private func downloadAndInstall() async throws {
        let bytes=try await data(manifestURL,limit:16_384)
        let manifest=try JSONDecoder().decode(Manifest.self,from:bytes)
        guard manifest.build>currentBuild, manifest.mac_sha256.count==64 else { return }
        let archive=try await data(zipURL,limit:100_000_000)
        let digest=SHA256.hash(data:archive).map{String(format:"%02x",$0)}.joined()
        guard digest==manifest.mac_sha256.lowercased() else { throw Problem("The update checksum did not match.") }
        let current=Bundle.main.bundleURL
        guard current.pathExtension=="app" else { return }
        let temporary=FileManager.default.temporaryDirectory.appendingPathComponent("BrandDeskUpdate-"+UUID().uuidString)
        let extracted=temporary.appendingPathComponent("Files")
        try FileManager.default.createDirectory(at:extracted,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:temporary) }
        let zip=temporary.appendingPathComponent("BrandDesk-Mac.zip")
        try archive.write(to:zip)
        try await run("/usr/bin/ditto",["-x","-k",zip.path,extracted.path])
        let downloaded=extracted.appendingPathComponent("BrandDesk.app")
        guard let bundle=Bundle(url:downloaded), bundle.bundleIdentifier==Bundle.main.bundleIdentifier,
              let executable=bundle.executablePath, FileManager.default.isExecutableFile(atPath:executable),
              (bundle.object(forInfoDictionaryKey:"CFBundleVersion") as? String).flatMap(Int.init)==manifest.build else {
            throw Problem("The update bundle is invalid.")
        }
        try await run("/usr/bin/codesign",["--verify","--deep","--strict",downloaded.path])
        let parent=current.deletingLastPathComponent()
        let backup=parent.appendingPathComponent(".BrandDesk-backup-"+UUID().uuidString)
        do {
            try FileManager.default.moveItem(at:current,to:backup)
            do {
                try FileManager.default.moveItem(at:downloaded,to:current)
            } catch {
                try? FileManager.default.moveItem(at:backup,to:current)
                throw error
            }
            try? FileManager.default.removeItem(at:backup)
        }
        notice="BrandDesk \(manifest.version) (build \(manifest.build)) downloaded. Restart BrandDesk to use it."
    }
}
