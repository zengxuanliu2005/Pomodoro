import AppKit
import SwiftUI
import CoreServices

struct FocusScene:Identifiable,Codable,Equatable {
    var id = UUID().uuidString
    var name: String
    // A missing key means unmanaged. Only an explicit restriction may hide an app.
    var managed: [String:Bool] = [:]
    var notifications: Set<String> = []
    var hide = false
    var systemFocus = false
    var limited: [String] { managed.filter{!$0.value}.keys.sorted() }
    func restricts(_ bundle:String) -> Bool {
        managed[bundle] == false && !InstalledApp.protected(bundle)
    }
}
struct FocusPreferences:Codable {
    var scenes = [FocusScene(name:"论文写作"),FocusScene(name:"阅读文献"),FocusScene(name:"编程")]
    var defaultID:String?
    var assignments:[String:String]=[:]
    var track = false
    func resolved(id:String?,items:[Todo])->FocusScene? {
        let path = id.map{TaskTree(items).path($0)} ?? []
        let key = path.compactMap {assignments[$0]}.first ?? defaultID
        return scenes.first{$0.id==key}
    }
}
struct Usage:Codable {
    var switches = 0
    var seconds = 0.0
}
struct InstalledApp:Identifiable,Hashable,Sendable {
    let id: String
    let name: String
    let url:URL
    let days:Int
    static func protected(_ id:String) -> Bool {
        let value=id.lowercased()
        let exempt=["com.googlecode.iterm2","com.mitchellh.ghostty","dev.warp.warp-stable",
                    "org.alacritty","net.kovidgoyal.kitty","com.github.wez.wezterm","com.raycast.macos"]
        if value.isEmpty || value.hasPrefix("local.pomodoro.") || exempt.contains(value) {return true}
        if value.hasPrefix("com.apple.") {
            return !["com.apple.safari","com.apple.mail","com.apple.music","com.apple.podcasts","com.apple.news","com.apple.tv","com.apple.ichat","com.apple.messages","com.apple.books","com.apple.ibooks"].contains(value)
        }
        return false
    }
    static func load(_ url:URL,from:Date)->InstalledApp? {
        guard url.pathExtension.lowercased()=="app",let bundle=Bundle(url:url),let id=bundle.bundleIdentifier,
              id != Bundle.main.bundleIdentifier,
              bundle.object(forInfoDictionaryKey:"LSUIElement") as? Bool != true,
              bundle.object(forInfoDictionaryKey:"LSBackgroundOnly") as? Bool != true else{return nil}
        let name = (bundle.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey:"CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        var dates:[Date]=[]
        if let item=MDItemCreate(kCFAllocatorDefault,url.path as CFString) {
            dates = MDItemCopyAttribute(item,"kMDItemUsedDates" as CFString) as? [Date] ?? []
        }
        return InstalledApp(id:id,name:name,url:url,days:Set(dates.filter{$0>=from && $0<=Date()}.map(\.dayKey)).count)
    }
    static func catalog()->[InstalledApp] {
        let manager=FileManager.default
        let start=Date.local.startOfDay(for:Date().shifted(-6))
        var apps=[String:InstalledApp]()
        for base in ["/Applications",manager.homeDirectoryForCurrentUser.path+"/Applications","/System/Applications"] {
            for folder in [base, base+"/Utilities"] {
                guard let files=try? manager.contentsOfDirectory(at:URL(fileURLWithPath:folder),includingPropertiesForKeys:nil,options:.skipsHiddenFiles) else{continue}
                for url in files {
                    if let app=load(url,from:start) {apps[app.id]=app}
                }
            }
        }
        return Array(apps.values)
    }
}

struct SystemReport:Codable,Equatable {
    var days:[StatDay]
    var updated:Date
    var verifiedSnapshot:Bool?
    var total:Int {days.reduce(0){$0+$1.total}}
    var subtotal:Int {days.reduce(0){$0+$1.counts.values.reduce(0,+)}}
    var discrepancy:Bool {days.contains{$0.total != $0.counts.values.reduce(0,+)}}
    func count(_ app:InstalledApp) -> Int? {
        let forms:[String:[String]] = [
            "com.tencent.xinwechat":["com.tencent.xin","微信","wechat"],
            "com.tencent.qq":["qq"],"com.apple.mail":["com.apple.mobilemail","邮件","mail"],
            "com.apple.ical":["com.apple.mobilecal","日历","calendar"],
            "com.apple.mobilesms":["信息","messages"],"com.apple.ichat":["信息","messages"]
        ]
        let keys=Set([app.name.lowercased(),app.id.lowercased(),app.url.deletingPathExtension().lastPathComponent.lowercased()] + (forms[app.id.lowercased()] ?? []))
        let matches=days.flatMap{$0.counts}.filter{keys.contains($0.key.lowercased())}
        return matches.isEmpty ? nil : matches.reduce(0){$0+$1.value}
    }
}
struct StatDay:Codable,Equatable {
    let key:String
    let total:Int
    let counts:[String:Int]
}

