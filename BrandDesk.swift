import Combine
import SwiftUI
import AppKit
import UniformTypeIdentifiers

let accent = Color(red:0.33,green:0.27,blue:0.87)
let palette: [Color] = [accent,.teal,.pink,.orange,.blue,.purple,.indigo,.green]
enum Filter: String, CaseIterable {
    case all = "All profiles", live = "Running", archived = "Archived"
    var icon:String { switch self { case .all: "square.grid.2x2"; case .live: "play.circle"; case .archived: "archivebox" } }
    func includes(_ b: Brand) -> Bool {
        switch self { case .all: !b.archived; case .live: b.pid != nil; case .archived: b.archived }
    }
}

struct Avatar: View {
    let brand: Brand
    var body: some View {
        let color = palette.indices.contains(brand.color) ? palette[brand.color] : accent
        let letters = brand.name.split(separator:" ").prefix(2).compactMap(\.first)
        Text(letters.isEmpty ? "?" : String(letters).uppercased())
            .font(.system(size:17,weight:.bold,design:.rounded)).foregroundStyle(color)
            .frame(width:46,height:46).background(color.opacity(0.13),in:RoundedRectangle(cornerRadius:14))
    }
}
struct Editor: View {
    @Environment(\.dismiss) var dismiss
    @ObservedObject var store: Store
    @State var brand: Brand
    @State private var problem=""
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:14) {
                Avatar(brand:brand)
                VStack(alignment:.leading,spacing:4) {
                    Text(store.brands.contains(where:{$0.id==brand.id}) ? "Edit profile":"New profile").font(.title2.bold())
                    Text("Sign in to TikTok in the ClearCote window.").foregroundStyle(.secondary)
                }
            }
            Divider()
            VStack(alignment:.leading) {
                Text("Brand name").fontWeight(.medium)
                TextField("Brand name",text:$brand.name)
            }
            VStack(alignment:.leading) {
                Text("TikTok handle (optional)").fontWeight(.medium)
                TextField("@username",text:$brand.handle)
                Text("A label for your reference only.").font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment:.leading) {
                Text("Proxy string (optional)").fontWeight(.medium)
                TextField("host:port:user:pass or http://user:pass@host:port",text:$brand.proxy)
                Text("Saving a running profile switches new connections to this IP without closing its session.").font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment:.leading) {
                Picker("Device profile",selection:$brand.device) {
                    ForEach(DeviceProfile.allCases,id:\.self) { item in Text(item.label).tag(item) }
                }
                Text("Android uses a persistent mobile identity. Close and reopen the browser after changing this setting.").font(.caption).foregroundStyle(.secondary)
            }
            Picker("Open to",selection:$brand.destination) {
                ForEach(Destination.allCases,id:\.self) { item in Text(item.rawValue).tag(item) }
            }
            HStack(spacing:12) {
                Text("Color")
                ForEach(palette.indices,id:\.self) { i in
                    Button { brand.color=i } label: {
                        Circle().fill(palette[i]).frame(width:24,height:24)
                            .overlay { if i==brand.color { Image(systemName:"checkmark").bold().foregroundStyle(.white) } }
                    }.buttonStyle(.plain).accessibilityLabel("Color \(i+1)")
                }
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save profile") {
                    do { try store.save(brand); dismiss() } catch { problem=error.localizedDescription }
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.controlSize(.large).padding(26).frame(width:440).tint(accent)
    }
}

struct Dashboard: View {
    @StateObject private var store = Store()
    @StateObject private var updater = AutoUpdater()
    @State private var filter=Filter.all
    @State private var search=""
    @State private var editing: Brand?
    @State private var closing: Brand?
    @State private var deleting: Brand?
    @State private var help=false
    private let tick=Timer.publish(every:2,on:.main,in:.common).autoconnect()
    var visible:[Brand] {
        store.brands.filter { filter.includes($0) && (search.isEmpty || ($0.name+" "+$0.label).localizedCaseInsensitiveContains(search)) }
    }
    func add() {
        filter = .all; search=""
        editing=Brand(color:store.brands.count % palette.count)
    }
    func launch(_ b:Brand) {
        Task { do { try await store.open(b.id) } catch { store.error=error.localizedDescription } }
    }
    @State private var transferNotice: String?
    func exportSettings(_ id: UUID? = nil) {
        let panel=NSSavePanel()
        panel.allowedContentTypes=[.json]
        panel.nameFieldStringValue=id == nil ? "BrandDesk-profiles.json":"BrandDesk-profile.json"
        panel.message="Export \(id == nil ? "all profiles, including archived ones" : "this profile") as settings only. Sign in again on the other computer."
        guard panel.runModal() == .OK, let url=panel.url else {return}
        do {
            guard !url.resolvingSymlinksInPath().path.hasPrefix(store.root.resolvingSymlinksInPath().path+"/") else {throw Problem("Choose a folder outside BrandDesk data.")}
            try store.exportSettings(id).write(to:url,options:.atomic)
            transferNotice="Saved \(url.lastPathComponent). Transfer this file to your other computer and choose Import profiles."
        } catch {store.error=error.localizedDescription}
    }
    func importSettings() {
        let panel=NSOpenPanel()
        panel.allowedContentTypes=[.json]
        panel.allowsMultipleSelection=false
        panel.message="Add profiles from a BrandDesk export. Existing names will be skipped."
        guard panel.runModal() == .OK, let url=panel.url else {return}
        do {
            let attrs=try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
            guard attrs.isRegularFile==true, (attrs.fileSize ?? Int.max)<=4194304 else {throw Problem("Choose a settings file up to 4 MB.")}
            let result=try store.importSettings(Data(contentsOf:url))
            search="";filter = .all
            transferNotice="Added \(result.added). Skipped \(result.skipped) matching names. Archived profiles stay in Archived. Sign in to each new profile in ClearCote."
        } catch {store.error=error.localizedDescription}
    }
    var sidebar: some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:10) {
                Image(systemName:"rectangle.stack.fill").font(.system(size:20)).foregroundStyle(.white)
                    .frame(width:36,height:36).background(accent.gradient,in:RoundedRectangle(cornerRadius:11))
                Text("BrandDesk").font(.system(size:19,weight:.bold,design:.rounded))
            }.padding(.bottom,4).padding(.leading,8)
            Text(updater.versionLabel).font(.caption).foregroundStyle(.white.opacity(0.55))
                .padding(.leading,8).padding(.bottom,28)
            Text("WORKSPACE").font(.caption.bold()).tracking(1.4).foregroundStyle(.white.opacity(0.55)).padding(.leading,12).padding(.bottom,6)
            ForEach(Filter.allCases,id:\.self) { f in
                Button { filter=f; search="" } label: {
                    HStack(spacing:10) {
                        Image(systemName:f.icon).frame(width:18)
                        Text(f.rawValue).fontWeight(.medium)
                        Spacer()
                        Text(String(store.brands.filter(f.includes).count)).monospacedDigit().font(.caption.bold())
                            .padding(.horizontal,6).padding(.vertical,3).background(.white.opacity(0.1),in:Capsule())
                    }.padding(.horizontal,12).frame(height:41)
                        .background(filter==f ? accent : .clear,in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Spacer()
            Button {importSettings()} label:{Label("Import profiles",systemImage:"square.and.arrow.down")}.buttonStyle(.plain).padding(.horizontal,10).padding(.vertical,6).disabled(store.locked)
            Button {exportSettings()} label:{Label("Export all profiles",systemImage:"square.and.arrow.up")}.buttonStyle(.plain).padding(.horizontal,10).padding(.vertical,6).disabled(store.brands.isEmpty)
            Button {help=true} label:{ Label("How it works",systemImage:"questionmark.circle") }.buttonStyle(.plain).padding(10)
            Divider().overlay(.white.opacity(0.15))
            Label("Saved on this Mac",systemImage:"internaldrive").font(.callout).foregroundStyle(.white.opacity(0.69)).padding(10)
        }.foregroundStyle(.white).padding(.horizontal,16).padding(.vertical,26).frame(width:218)
            .background(Color(red:0.09,green:0.10,blue:0.17))
    }
    func card(_ b:Brand) -> some View {
        let live=b.pid != nil
        let busy=store.busy.contains(b.id)
        return VStack(alignment:.leading,spacing:17) {
            HStack {
                Avatar(brand:b)
                VStack(alignment:.leading,spacing:4) {
                    Text(b.name).font(.headline).lineLimit(1).help(b.name)
                    Text(b.label).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Menu {
                    Button("Edit profile") { editing=b }
                    Button("Export profile…") { exportSettings(b.id) }
                    if !b.archived {
                        Button("Open TikTok login") {
                            Task { do { try await store.open(b.id,destination:.login) } catch { store.error=error.localizedDescription } }
                        }
                    }
                    if live {
                        Button("Open start page") {
                            Task { do { try await store.open(b.id,newTab:true) } catch { store.error=error.localizedDescription } }
                        }
                    } else {
                        Button(b.archived ? "Restore profile":"Archive profile") { store.archive(b.id) }
                        Divider()
                        Button(role: .destructive) { deleting=b } label: {
                            Label("Delete profile…", systemImage:"trash")
                        }
                    }
                } label:{ Image(systemName:"ellipsis").font(.title3) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(busy).accessibilityLabel("Profile options")
            }
            HStack {
                Label(b.destination.rawValue+" · "+b.device.label,systemImage:b.device == .android ? "iphone" : "desktopcomputer").lineLimit(1)
                Spacer()
                Text(b.locationLabel).help(b.proxyIP.isEmpty ? "Current browser exit location" : b.proxyIP)
                Spacer()
                if let date=b.last { Text(date,style:.relative).lineLimit(1).help("Time since last launch") }
                else { Text("Never opened") }
            }.font(.callout).foregroundStyle(.secondary)
            Divider()
            HStack {
                Circle().fill(live ? Color.green:.gray.opacity(0.6)).frame(width:8,height:8)
                Text(busy ? "Working…" : b.archived ? "Archived" : live ? "Running":"Closed").font(.callout.weight(.medium))
                Spacer()
                if b.archived { Button("Restore") {store.archive(b.id)} }
                else {
                    if live { Button("Close") { closing=b } }
                    Button { launch(b) } label: {
                        Label(live ? "Focus":"Open",systemImage:live ? "macwindow":"arrow.up.right").frame(minWidth:58)
                    }.buttonStyle(.borderedProminent)
                }
            }.controlSize(.regular).disabled(busy)
        }.padding(18).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:17))
            .overlay(RoundedRectangle(cornerRadius:17).stroke(.secondary.opacity(0.16)))
    }
    var empty:some View {
        VStack(spacing:14) {
            Image(systemName:search.isEmpty ? "rectangle.stack.badge.plus":"magnifyingglass").font(.system(size:38,weight:.medium))
                .foregroundStyle(accent).frame(width:88,height:88).background(accent.opacity(0.1),in:RoundedRectangle(cornerRadius:26))
            Text(!search.isEmpty ? "No matching profiles":filter == .all ? "Add your first brand":filter == .live ? "No browsers running":"No archived profiles").font(.title2.bold())
            if !search.isEmpty { Button("Clear search") { search="" } }
            else if filter == .all {
                Text("Each brand opens in its own ClearCote profile.\nClearCote keeps your sign-in between visits.")
                    .multilineTextAlignment(.center).lineSpacing(4).foregroundStyle(.secondary)
                Button("Create profile",action:add).buttonStyle(.borderedProminent).controlSize(.large).disabled(store.locked)
            } else {Button("View all profiles") {filter = .all}}
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    var body: some View {
        HStack(spacing:0) {
            sidebar
            VStack(alignment:.leading,spacing:20) {
                HStack {
                    VStack(alignment:.leading,spacing:5) {
                        Text(filter.rawValue).font(.system(size:28,weight:.bold))
                        Text("TikTok  /  ClearCote").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(action:add) { Label("New profile",systemImage:"plus") }
                        .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut("n").disabled(store.locked)
                }
                HStack {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search brands or handles",text:$search).textFieldStyle(.plain)
                    if !search.isEmpty {Button {search=""} label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}
                }.padding(11).background(.background,in:RoundedRectangle(cornerRadius:10))
                    .overlay(RoundedRectangle(cornerRadius:10).stroke(.secondary.opacity(0.2)))
                if visible.isEmpty { empty }
                else {
                    ScrollView {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:300),spacing:15)],spacing:15) {
                            ForEach(visible) { b in card(b) }
                        }.padding(1)
                    }
                }
            }.padding(28).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(nsColor:.windowBackgroundColor))
        }.frame(minWidth:750,minHeight:530).tint(accent)
        .onAppear {
            store.refresh()
            updater.check()
            do { try store.prepareBridge() } catch { store.error=error.localizedDescription }
        }.onReceive(tick) { _ in
            store.refresh()
            updater.check()
            Task { await store.pollBridge() }
        }
        .sheet(item:$editing) { draft in Editor(store:store,brand:draft) }
        .alert("Close \(closing?.name ?? "profile")?",isPresented:Binding(get:{closing != nil},set:{ if !$0 {closing=nil} }),presenting:closing) { b in
            Button("Cancel",role:.cancel) {}
            Button("Close browser") { Task {do {try await store.close(b.id)} catch {store.error=error.localizedDescription}} }
        } message:{ _ in Text("Save any drafts first. All ClearCote windows for this brand will quit. The profile stays saved.") }
        .alert("Delete \(deleting?.name ?? "profile")?",isPresented:Binding(get:{deleting != nil},set:{ if !$0 {deleting=nil} }),presenting:deleting) { b in
            Button("Cancel",role:.cancel) {}
            Button("Delete profile",role:.destructive) {
                do { try store.delete(b.id) } catch { store.error=error.localizedDescription }
            }
        } message:{ _ in
            Text("This removes the profile from BrandDesk and moves its local ClearCote data, including sign-ins, to the Trash. Your TikTok account is unaffected. Use Archive if you want to restore the profile in BrandDesk.")
        }
        .alert("Profile transfer",isPresented:Binding(get:{transferNotice != nil},set:{if !$0 {transferNotice=nil}})) {Button("OK"){transferNotice=nil}} message:{Text(transferNotice ?? "")}
        .alert("Automatic update",isPresented:Binding(get:{updater.notice != nil},set:{if !$0 {updater.notice=nil}})) {Button("OK"){updater.notice=nil}} message:{Text(updater.notice ?? "")}
        .alert("BrandDesk",isPresented:Binding(get:{store.error != nil},set:{if !$0 {store.error=nil}})) {Button("OK"){store.error=nil}} message:{Text(store.error ?? "")}
        .alert("Using BrandDesk",isPresented:$help) {Button("Got it"){}} message:{
            Text("Create a profile and click Open. Sign in manually in ClearCote. The handle is a label, so check the active account before posting. Choose Desktop or Android when editing a profile; device changes apply after closing and reopening its browser.\n\nFocus brings the browser forward. If you closed its last window, use … → Open start page. Close quits only that brand. Archive hides a closed profile and preserves its data. Choose … → Delete profile to remove it and trash its browser data.\n\nProfiles are stored in ~/Library/Application Support/BrandDesk. Quitting the dashboard leaves browsers open.")
        }
    }
}
@main struct BrandDesk: App {
    var body: some Scene {
        Window("BrandDesk",id:"dashboard") { Dashboard() }.defaultSize(width:1020,height:670)
    }
}
