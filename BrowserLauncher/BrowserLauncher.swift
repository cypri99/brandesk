import AppKit
import Darwin

/// The only macOS component allowed to launch, focus, or close profile windows.
@MainActor final class BrowserLauncher {
    struct Instance {
        let pid: pid_t
        let launched: Date
    }
    private struct Runtime: Decodable {
        let browser_pid: pid_t
        let helper_pid: pid_t
        let port: Int
        let executable: String
    }
    private struct Location: Decodable {
        let country: String?
        let ip: String?
        let error: String?
    }
    private var helpers: [pid_t:Process] = [:]

    private func runtime(_ directory: URL) -> Runtime? {
        let url=directory.appendingPathComponent("clearcote-runtime.json")
        guard let data=try? Data(contentsOf:url) else { return nil }
        return try? JSONDecoder().decode(Runtime.self,from:data)
    }
    func location(_ directory: URL) -> (country: String, ip: String, unavailable: Bool)? {
        let url=directory.appendingPathComponent("clearcote-location.json")
        guard let data=try? Data(contentsOf:url), let state=try? JSONDecoder().decode(Location.self,from:data) else { return nil }
        return (state.country ?? "",state.ip ?? "",state.error != nil)
    }
    func setProxy(_ directory: URL, _ proxy: String) throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let data=try JSONSerialization.data(withJSONObject:["proxy":proxy])
        let url=directory.appendingPathComponent("clearcote-proxy.json")
        try data.write(to:url,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
    }

    private func application(_ pid: pid_t, directory: URL) -> NSRunningApplication? {
        guard let state=runtime(directory), state.browser_pid==pid,
              let app=NSRunningApplication(processIdentifier:pid), !app.isTerminated,
              let executable=app.executableURL?.resolvingSymlinksInPath().path,
              executable==URL(fileURLWithPath:state.executable).resolvingSymlinksInPath().path else { return nil }
        return app
    }
    private func processLaunchDate(_ pid: pid_t) -> Date? {
        var info=proc_bsdinfo()
        let size=Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,size)==size else { return nil }
        return Date(timeIntervalSince1970:Double(info.pbi_start_tvsec)+Double(info.pbi_start_tvusec)/1_000_000)
    }
    private func owned(_ brand: Brand, directory: URL) -> NSRunningApplication? {
        guard let pid=brand.pid, let stamp=brand.launched,
              let app=application(pid,directory:directory), processLaunchDate(pid)==stamp else { return nil }
        return app
    }
    func running(_ brand: Brand, directory: URL) -> Bool { owned(brand,directory:directory) != nil }

    private func sourceRoot() -> URL {
        URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
    }
    private func helper() throws -> URL {
        let fm=FileManager.default
        if let configured=ProcessInfo.processInfo.environment["BRANDDESK_CLEARCOTE_HELPER"] {
            let url=URL(fileURLWithPath:configured)
            if fm.isReadableFile(atPath:url.path) { return url }
            throw Problem("BRANDDESK_CLEARCOTE_HELPER does not point to the ClearCote helper.")
        }
        let candidates=[
            Bundle.main.resourceURL?.appendingPathComponent("clearcote_bridge.py"),
            sourceRoot().appendingPathComponent("BrowserLauncher/clearcote_bridge.py"),
            URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent("BrowserLauncher/clearcote_bridge.py"),
        ].compactMap{$0}
        if let url=candidates.first(where:{fm.isReadableFile(atPath:$0.path)}) { return url }
        throw Problem("The ClearCote helper is missing. Reinstall BrandDesk.")
    }
    private func python() throws -> URL {
        let fm=FileManager.default
        if let configured=ProcessInfo.processInfo.environment["BRANDDESK_CLEARCOTE_PYTHON"] {
            let url=URL(fileURLWithPath:configured)
            if fm.isExecutableFile(atPath:url.path) { return url }
            throw Problem("BRANDDESK_CLEARCOTE_PYTHON does not point to a Python executable.")
        }
        let support=fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("BrandDesk/Clearcote/bin/python")
        let candidates=[support,sourceRoot().appendingPathComponent(".venv/bin/python"),URL(fileURLWithPath:"/usr/bin/python3")]
        if let url=candidates.first(where:{fm.isExecutableFile(atPath:$0.path)}) { return url }
        throw Problem("Python 3 is required for ClearCote. Run ./setup-clearcote.sh first.")
    }
    private func error(_ directory: URL) -> String {
        let url=directory.appendingPathComponent("clearcote-error.txt")
        guard let text=try? String(contentsOf:url,encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines), !text.isEmpty else {
            return "ClearCote exited before its window was ready. Run ./setup-clearcote.sh and try again."
        }
        return text
    }
    private func openPage(_ directory: URL, _ page: String, _ app: NSRunningApplication) async throws {
        guard let state=runtime(directory), let encoded=page.addingPercentEncoding(withAllowedCharacters:.alphanumerics),
              let url=URL(string:"http://127.0.0.1:\(state.port)/json/new?\(encoded)") else {
            throw Problem("The ClearCote local control endpoint is unavailable. Reopen this profile.")
        }
        var request=URLRequest(url:url)
        request.httpMethod="PUT"
        request.timeoutInterval=15
        let (_,response)=try await URLSession.shared.data(for:request)
        guard let http=response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw Problem("ClearCote could not open the requested page.")
        }
        if !app.activate(options:[.activateAllWindows]) {
            throw Problem("The page opened, but ClearCote could not be focused.")
        }
    }

    func open(_ brand: Brand, directory: URL, destination: Destination?, newTab: Bool) async throws -> Instance? {
        guard !brand.archived else { throw Problem("Restore this profile before opening it.") }
        let page=(destination ?? brand.destination).url
        if let app=owned(brand,directory:directory) {
            if newTab || destination != nil {
                try await openPage(directory,page,app)
            } else if !app.activate(options:[.activateAllWindows]) {
                throw Problem("Couldn't focus ClearCote. Check the Dock for this profile.")
            }
            return nil
        }
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try setProxy(directory,brand.proxy)
        for name in ["clearcote-runtime.json","clearcote-error.txt","clearcote-helper.log"] {
            try? FileManager.default.removeItem(at:directory.appendingPathComponent(name))
        }
        let logURL=directory.appendingPathComponent("clearcote-helper.log")
        FileManager.default.createFile(atPath:logURL.path,contents:nil)
        let log=try FileHandle(forWritingTo:logURL)
        let task=Process()
        task.executableURL=try python()
        task.arguments=[try helper().path,directory.path,page,brand.device.rawValue]
        task.standardOutput=log
        task.standardError=log
        task.terminationHandler={_ in try? log.close()}
        try task.run()
        let deadline=Date().addingTimeInterval(180)
        repeat {
            if let state=runtime(directory), application(state.browser_pid,directory:directory) != nil,
               let launched=processLaunchDate(state.browser_pid) {
                helpers[state.browser_pid]=task
                return Instance(pid:state.browser_pid,launched:launched)
            }
            if !task.isRunning {
                throw Problem(error(directory))
            }
            try await Task.sleep(nanoseconds:250_000_000)
        } while Date()<deadline
        task.terminate()
        throw Problem("ClearCote took too long to start. Check the installation, license and network.")
    }

    func close(_ brand: Brand, directory: URL) async throws {
        guard let pid=brand.pid, let app=owned(brand,directory:directory) else {return}
        guard app.terminate() else { throw Problem("ClearCote declined to quit. Close this profile in its browser menu.") }
        for _ in 0..<60 {
            if app.isTerminated {
                helpers.removeValue(forKey:pid)
                return
            }
            try await Task.sleep(nanoseconds:150_000_000)
        }
        throw Problem("ClearCote is still running. Check for an unsaved draft or a confirmation dialog.")
    }
}
