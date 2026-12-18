import Foundation
import SQLite3

// No user paths, keys, network credentials or wall-clock sleeps.
func stressEngine(in directory:URL)async throws {
    let root=directory.appendingPathComponent("races")
    let db=try Database(root)
    let core=try Engine(db)
    _=try await core.open()
    let start=Date()
    func encoded(_ type:String,_ fields:Fields,_ revision:Int)throws->Data {
        var input=fields;input["type"]=type;input["revision"]=revision
        return try JSONSerialization.data(withJSONObject:input)
    }
    let now=Date.milliseconds
    _=try await core.execute(encoded("add",["items":[["name":"A"],["name":"B"]]],0),from:.native)
    let seed=await core.current()
    var wins=0,rejected=0
    for batch in 0..<100 {
        let v=await core.current().revision
        let inputs=try (0..<32).map{ index in
            try encoded("edit",["id":seed.tasks[index%2].id,"name":"batch-\(batch)-\(index)","target":index],v)
        }
        let result=try await withThrowingTaskGroup(of:Int.self){g in
            for i in inputs.indices {
                g.addTask {
                    do {
                        _=try await core.execute(inputs[i],from:i%4<2 ? .native:.web)
                        return 1
                    } catch is Outdated {return 0}
                }
            }
            var accepted=0
            for try await n in g {accepted+=n}
            return accepted
        }
        let after=await core.current()
        try require(result==1 && after.revision==v+1 && after.tasks.count==2,"并发版本检查失败。")
        for row in after.tasks where row.name.hasPrefix("batch-") {
            try require(row.name.hasSuffix("-\(row.target)"),"出现了混合提交。")
        }
        wins+=result;rejected+=inputs.count-result
    }
    print("100 轮共 3200 次并发修改。提交 \(wins)，明确拒绝过期操作 \(rejected)，耗时 \(Int(-start.timeIntervalSinceNow*1000)) 毫秒。")

    // A UI that has already received a newer version still carries the
    // original edit form. Allow unrelated changes but reject conflicting ones.
    let before=await core.current()
    let a=before.tasks[0],b=before.tasks[1]
    let base:Fields=["name":a.name,"target":a.target]
    let changed=try await core.execute(encoded("edit",["id":a.id,"name":"桌面","target":a.target,"expected":base],before.revision),from:.native)
    let editB:Fields=["id":b.id,"name":"网页","target":b.target]
    let (stale,_)=await core.webRequest(try encoded("edit",editB,before.revision))
    try require(stale==409)
    let synced=try await core.execute(encoded("edit",editB,changed.revision),from:.web)
    try require(synced.tasks[0].name=="桌面" && synced.tasks[1].name=="网页")
    let (collision,_)=await core.webRequest(try encoded("edit",["id":a.id,"name":"旧输入","target":a.target,"expected":base],synced.revision))
    try require(collision != 200)
    let merged=try await core.execute(encoded("edit",["id":a.id,"name":a.name,"target":999,"expected":base],synced.revision),from:.web)
    try require(merged.tasks[0].name=="桌面" && merged.tasks[0].target==999)
    let token=UUID().uuidString
    let plan:Fields=["token":token,"day":Date().dayKey,"refs":[String:String](),"plan":["settings":["focus":45]]]
    do {_=try await core.execute(encoded("assistantApply",plan,before.revision),from:.native);throw LocalFailure("过期 AI 操作未拒绝。")}catch is Outdated {}
    let (invalid,_)=await core.webRequest(Data("{".utf8))
    try require(invalid==400)
    let r=merged.revision
    for bad in [0,101] {
        let (code,_)=await core.webRequest(try encoded("add",["items":Array(repeating:["name":"超限"],count:bad)],r))
        try require(code==400)
    }
    let hundred=Array(repeating:["name":String(repeating:"例",count:120)],count:100)
    let bulk=try await core.execute(encoded("add",["items":hundred],r),from:.native)
    try require(bulk.tasks.count==102)
    for item in [["name":String(repeating:"例",count:121)],["name":" "]] {
        let (code,_)=await core.webRequest(try encoded("add",["items":[item]],bulk.revision))
        try require(code==400)
    }
    let unchanged=await core.current()
    try require(unchanged.revision==bulk.revision)
    print("同字段冲突、跨任务重试、不同字段合并、AI 过期、100 项和 120 字边界通过。")

    // Simulate a disk failure in the middle of a transaction. Only a new
    // test DB is addressed. The clock row must also roll back.
    var other:OpaquePointer?
    try require(sqlite3_open_v2(root.appendingPathComponent(Database.filename).path,&other,SQLITE_OPEN_READWRITE,nil)==SQLITE_OK)
    defer {sqlite3_close(other)}
    try require(sqlite3_exec(other,"CREATE TRIGGER fail_write BEFORE INSERT ON records WHEN NEW.key='tasks' BEGIN SELECT RAISE(ABORT,'fixture'); END;",nil,nil,nil)==SQLITE_OK)
    let (fault,_)=await core.webRequest(try encoded("add",["items":[["name":"失败"]]],bulk.revision))
    let afterFault=await core.current()
    let disk=try db.read()!
    try require(fault != 200 && afterFault.revision==bulk.revision && disk.state.revision==bulk.revision && disk.state.tasks.count==102)
    try require(sqlite3_exec(other,"DROP TRIGGER fail_write",nil,nil,nil)==SQLITE_OK)
    let started=try await core.execute(encoded("start",[:],bulk.revision),from:.native,at:now)
    let end=started.timer.deadline!
    let paused=try encoded("pause",[:],started.revision)
    await withTaskGroup(of:Void.self) {g in
        for i in 0..<64 {
            g.addTask{
                if i.isMultiple(of:2) {_=try? await core.tick(at:end)}
                else {_=try? await core.execute(paused,from:.web,at:end)}
            }
        }
    }
    let final=await core.current(end)
    try require(final.revision==started.revision+1 && final.history.values.map(\.count).reduce(0,+)==1 && final.timer.phase == .short)
    try require(final.history.values.map(\.focusMs).reduce(0,+)==started.timer.duration)
    print("SQLite 写入中断回滚、64 次到点与暂停争用均通过，只结算 1 次。")
    await core.shutdown()
    try await restartTest(directory)
}

private func restartTest(_ parent:URL) async throws {
    let dir=parent.appendingPathComponent("reload")
    let start=Date.milliseconds
    func create()async throws {
        let db=try Database(dir)
        var doc=Document()
        for batch in 0..<50 {
            let rows=(0..<100).map{["name":"Sample \(batch)-\($0)"]}
            try doc.apply("add",["items":rows],at:start)
        }
        for n in 0..<1000 {
            let k=Date(ms:start).shifted(-n-1).dayKey
            doc.state.history[k]=DayInfo(count:1,focusMs:60000,cycles:0,note:"Sample")
        }
        try doc.apply("start",at:start)
        try db.commit(doc,initial:true)
    }
    try await create()
    let database=try Database(dir)
    let engine=try Engine(database)
    let restored=try await engine.open(at:start+3*86400000)
    try require(restored.tasks.count==5000 && restored.history.values.map(\.count).reduce(0,+)==1001)
    try require(restored.history.values.map(\.focusMs).reduce(0,+)==1025*60000)
    try require(restored.timer.phase == .short && !restored.timer.active)
    let record=try await engine.tick(at:start+4*86400000)
    try require(record.revision==restored.revision && record.tasks.last?.name=="Sample 49-99")
    let data=try restored.browserData()
    let roundTrip=try JSONDecoder().decode(Snapshot.self,from:data)
    try require(roundTrip.tasks.count==5000 && roundTrip.history.count==restored.history.count)
    await engine.shutdown()
    print("5000 项任务与 1000 天记录写入、重开和网页解码通过，离线 3 天只结算一段。")
}
