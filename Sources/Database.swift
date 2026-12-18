import Foundation
import SQLite3
import Darwin

/// All persistent data lives here. Private records are never included in the browser snapshot.
/// A lock also serializes occasional synchronous writes by the macOS focus monitor.
final class Database:@unchecked Sendable {
    static let filename="Pomodoro.sqlite"
    let root:URL
    private let db:OpaquePointer
    private let lock=NSLock()
    private var lastBackup:String?
    private var backupFailure=false
    private let lease:Int32
    private static let failure=LocalFailure("数据库无法读写，请检查数据目录、权限和剩余空间。原记录已保留。")
    private static let copyBytes=unsafeBitCast(-1,to:sqlite3_destructor_type.self)

    init(_ directory:URL) throws {
        root=directory
        let fm=FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let fd=Darwin.open(directory.appendingPathComponent(".lock").path,O_RDWR|O_CREAT|O_CLOEXEC|O_NOFOLLOW,0o600)
        guard fd>=0 else {throw Self.failure}
        guard flock(fd,LOCK_EX|LOCK_NB)==0 else {Darwin.close(fd);throw LocalFailure("这份数据已在其他番茄钟窗口使用。")}
        lease=fd
        let path=directory.appendingPathComponent(Self.filename).path
        let exists=fm.fileExists(atPath:path)
        var handle:OpaquePointer?
        guard sqlite3_open_v2(path,&handle,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE|SQLITE_OPEN_FULLMUTEX|SQLITE_OPEN_NOFOLLOW,nil)==SQLITE_OK,let handle else {
            sqlite3_close(handle);Darwin.close(fd);throw Self.failure
        }
        db=handle
        sqlite3_busy_timeout(handle,1500)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:path)
        try exec("PRAGMA synchronous=FULL; PRAGMA trusted_schema=OFF;")
        if !exists {
            try exec("BEGIN; CREATE TABLE records (key TEXT PRIMARY KEY NOT NULL, value BLOB NOT NULL) WITHOUT ROWID; PRAGMA user_version=1; COMMIT;")
        }
        guard try scalar("PRAGMA user_version")=="1",try scalar("PRAGMA quick_check")=="ok" else {
            throw LocalFailure("数据版本或完整性检查失败，未覆盖原文件。")
        }
    }
    deinit {sqlite3_close(db);Darwin.close(lease)}
    private func exec(_ sql:String)throws {
        guard sqlite3_exec(db,sql,nil,nil,nil)==SQLITE_OK else {throw Self.failure}
    }
    private func statement<T>(_ sql:String,_ body:(OpaquePointer)throws->T)throws->T {
        var stmt:OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil)==SQLITE_OK,let stmt else {throw Self.failure}
        defer {sqlite3_finalize(stmt)}
        return try body(stmt)
    }
    private func scalar(_ sql:String)throws->String {
        try statement(sql){stmt in
            guard sqlite3_step(stmt)==SQLITE_ROW,let raw=sqlite3_column_text(stmt,0) else{throw Self.failure}
            return String(cString:raw)
        }
    }
    private func get(_ key:String)throws->Data? {
        try statement("SELECT value FROM records WHERE key=?"){stmt in
            guard sqlite3_bind_text(stmt,1,key,-1,Self.copyBytes)==SQLITE_OK else{throw Self.failure}
            let rc=sqlite3_step(stmt)
            if rc==SQLITE_DONE {return nil}
            guard rc==SQLITE_ROW,let p=sqlite3_column_blob(stmt,0) else{throw Self.failure}
            return Data(bytes:p,count:Int(sqlite3_column_bytes(stmt,0)))
        }
    }
    private func put(_ data:Data,key:String)throws {
        try statement("INSERT INTO records(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value WHERE value<>excluded.value"){stmt in
            guard sqlite3_bind_text(stmt,1,key,-1,Self.copyBytes)==SQLITE_OK,
                  data.withUnsafeBytes({sqlite3_bind_blob(stmt,2,$0.baseAddress,Int32($0.count),Self.copyBytes)})==SQLITE_OK,
                  sqlite3_step(stmt)==SQLITE_DONE else{throw Self.failure}
        }
    }
    #if MIGRATION
    func privateBytes(_ name:String)throws->Data? {try get("private."+name)}
    func importPrivate(_ data:Data,_ name:String)throws {try put(data,key:"private."+name)}
    #endif
    func loadPrivate<T:Decodable>(_ name:String,_ type:T.Type)throws->T? {
        try lock.withLock {
            guard let data=try get("private."+name) else{return nil}
            return try JSONDecoder().decode(T?.self,from:data)
        }
    }
    func savePrivate<T:Encodable>(_ value:T,_ name:String)throws {
        try lock.withLock {
            if try get("clock") != nil {attemptBackup()}
            try put(JSONEncoder().encode(value),key:"private."+name)
        }
    }
    func read()throws->Document? {
        try lock.withLock {
            let decoder=JSONDecoder()
            guard let data=try get("clock") else{
                try require(try scalar("SELECT count(*) FROM records WHERE key IN ('tasks','trash','history')")=="0","数据不完整，已中止加载。")
                return nil
            }
            guard let tasks=try get("tasks"),let history=try get("history"),let trash=try get("trash") else{throw Self.failure}
            var s=try decoder.decode(Snapshot.self,from:data)
            s.tasks=try decoder.decode([Todo].self,from:tasks)
            s.history=try decoder.decode([String:DayInfo].self,from:history)
            let doc=Document(state:s,trash:try decoder.decode([[Removed]].self,from:trash))
            try doc.validate()
            return doc
        }
    }
    struct AssistantRecord: Codable {
        let digest: Data
        let receipt: Snapshot.Receipt
    }

    func assistantRecord(_ token: String) throws -> AssistantRecord? {
        try lock.withLock {
            guard let data = try get("assistant." + token) else { return nil }
            return try JSONDecoder().decode(AssistantRecord.self, from: data)
        }
    }

    func commit(_ doc:Document,initial:Bool=false,assistant:(String,AssistantRecord)?=nil)throws {
        try doc.validate()
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys]
        var header=doc.state
        header.tasks=[];header.history=[:]
        let records = try [("clock",encoder.encode(header)),("tasks",encoder.encode(doc.state.tasks)),
                           ("history",encoder.encode(doc.state.history)),("trash",encoder.encode(doc.trash))]
        try lock.withLock {
            if !initial {attemptBackup()}
            try exec("BEGIN IMMEDIATE")
            do {
                for (name,bytes) in records {try put(bytes,key:name)}
                if let (token, record) = assistant {
                    try put(encoder.encode(record), key: "assistant." + token)
                }
                try exec("COMMIT")
            } catch {
                try? exec("ROLLBACK")
                throw error
            }
        }
    }
    var backupStatus:(String?,Bool){lock.withLock{(lastBackup,backupFailure)}}
    func backupIfDue(now:Date=Date()){lock.withLock{attemptBackup(now)}}
    private func attemptBackup(_ now:Date=Date()) {
        guard lastBackup != now.dayKey else{return}
        do {try backup(now);lastBackup=now.dayKey;backupFailure=false}
        catch {backupFailure=true}
    }
    private func backup(_ now:Date)throws {
        let fm=FileManager.default
        let folder=root.appendingPathComponent("Backups",isDirectory:true)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let destination=folder.appendingPathComponent("daily-\(now.dayKey).sqlite")
        if !fm.fileExists(atPath:destination.path) {
            let tmp=folder.appendingPathComponent(".\(UUID().uuidString).sqlite")
            defer {if fm.fileExists(atPath:tmp.path){try? fm.removeItem(at:tmp)}}
            try copySnapshot(tmp)
            try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:tmp.path)
            try fm.moveItem(at:tmp,to:destination)
        }
        let first=now.shifted(-29).dayKey
        for file in try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) {
            let name=file.lastPathComponent
            guard name.hasPrefix("daily-"),name.hasSuffix(".sqlite") else{continue}
            let key=String(name.dropFirst(6).dropLast(7))
            if validDay(key) && key<first {try fm.removeItem(at:file)}
        }
    }
    private func copySnapshot(_ target:URL)throws {
        var output:OpaquePointer?
        defer{sqlite3_close(output)}
        guard sqlite3_open_v2(target.path,&output,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE|SQLITE_OPEN_NOFOLLOW,nil)==SQLITE_OK,
              let handle=sqlite3_backup_init(output,"main",db,"main") else {throw Self.failure}
        let rc=sqlite3_backup_step(handle,-1)
        let done=sqlite3_backup_finish(handle)
        guard rc==SQLITE_DONE && done==SQLITE_OK else{throw Self.failure}
    }
}
