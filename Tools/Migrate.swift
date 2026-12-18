import Foundation
import Darwin

// A separate, local-only executable. Not embedded in the app or launched on open.
// Never updates an existing database. Publish the directory only after reopening
// the staged SQLite database and verifying both the public and private records.
@main struct Migrate {
    static let fm=FileManager.default
    static let privateNames=["scenes","usage","notification-counts"]
    static func main() {
        umask(0o077)
        do {
            let args=CommandLine.arguments
            try require(args.count==3,"需要旧数据目录和一个尚不存在的目标目录。")
            try run(source:URL(fileURLWithPath:args[1],isDirectory:true).standardizedFileURL,
                    destination:URL(fileURLWithPath:args[2],isDirectory:true).standardizedFileURL)
            print("完整性核对通过。计时、任务树、回收记录、日历和本机设置均已迁移。")
        } catch {
            let reason=(error as? LocalFailure)?.errorDescription ?? "源文件、目录权限或格式异常。"
            FileHandle.standardError.write(Data(("迁移已停止，原数据保留。"+reason+"\n").utf8))
            exit(1)
        }
    }
    static func read(_ source:URL)throws->[String:Data] {
        var result=[String:Data]()
        for path in ["state.json"]+privateNames.map({"native/"+$0+".json"}) {
            let file=source.appendingPathComponent(path)
            if !fm.fileExists(atPath:file.path) && path != "state.json" {continue}
            try require(file.resolvingSymlinksInPath().path.hasPrefix(source.resolvingSymlinksInPath().path+"/"))
            result[path]=try Data(contentsOf:file)
        }
        return result
    }
    static func normalized(_ value:Any)->Any {
        if let fields=value as? Fields {
            return fields.filter{!($0.value is NSNull)}.mapValues(normalized)
        }
        if let list=value as? [Any] {return list.map(normalized)}
        return value
    }
    static func verify(_ db:Database,original:[String:Data])throws {
        guard let document=try db.read(),let raw=original["state.json"] else {throw LocalFailure("记录不完整。")}
        let encoder=JSONEncoder()
        var rebuilt=try JSONSerialization.jsonObject(with:encoder.encode(document.state)) as! Fields
        rebuilt["trash"]=try JSONSerialization.jsonObject(with:encoder.encode(document.trash))
        let source=try JSONSerialization.jsonObject(with:raw)
        try require((normalized(source) as? NSDictionary)?.isEqual(normalized(rebuilt))==true,
                    "核对发现计时、任务或历史内容不一致。")
        for name in privateNames {
            let bytes=try db.privateBytes(name)
            try require(bytes==original["native/"+name+".json"],"本机设置与旧版不一致。")
        }
        _=try db.loadPrivate("scenes",FocusPreferences.self)
        _=try db.loadPrivate("usage",[String:[String:Usage]].self)
        _=try db.loadPrivate("notification-counts",SystemReport.self)
    }
    static func populate(_ db:Database,original:[String:Data])throws {
        guard let data=original["state.json"] else {throw LocalFailure("未找到旧版数据。")}
        struct Trash:Decodable {let trash:[[Removed]]}
        let decoder=JSONDecoder()
        let doc=try Document(state:decoder.decode(Snapshot.self,from:data),trash:decoder.decode(Trash.self,from:data).trash)
        try doc.validate()
        for name in privateNames {
            if let data=original["native/"+name+".json"] {try db.importPrivate(data,name)}
        }
        try db.commit(doc,initial:true)
        try verify(db,original:original)
        db.backupIfDue()
        try require(!db.backupStatus.1,"初始数据库备份未完成。")
    }
    static func run(source:URL,destination:URL)throws {
        try require(!fm.fileExists(atPath:destination.path),"目标已存在，不能重复导入。")
        let original=try read(source)
        let parent=destination.deletingLastPathComponent()
        let staging=parent.appendingPathComponent(".pomodoro-import-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:staging,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        defer {if fm.fileExists(atPath:staging.path){try? fm.removeItem(at:staging)}}
        let copy=staging.appendingPathComponent("Backups/Before-v2",isDirectory:true)
        try fm.createDirectory(at:copy.appendingPathComponent("native"),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        for (path,data) in original {try data.write(to:copy.appendingPathComponent(path),options:.withoutOverwriting)}
        try require(try read(copy)==original,"源数据快照校验失败。")
        try populate(Database(staging),original:original)
        try verify(Database(staging),original:original)
        try require(try read(source)==original,"旧版记录刚刚发生变化，请正常退出旧版后再试。")
        guard renamex_np(staging.path,destination.path,UInt32(RENAME_EXCL))==0 else {
            throw LocalFailure("目标无法创建或已经存在。")
        }
    }
}
