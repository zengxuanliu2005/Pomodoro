import Foundation
import PlanTransport
import SQLite3

private func rejected(_ action:()throws->Void) {
    do {try action();fatalError("unexpected success")} catch {}
}
private func payload(_ type:String,_ revision:Int,_ fields:Fields=[:])throws->Data {
    var args=fields
    args["type"]=type;args["revision"]=revision
    return try JSONSerialization.data(withJSONObject:args)
}

private func checkClock() throws {
    let m=60000.0,now=Date.local.startOfDay(for:Date()).timeIntervalSince1970*1000+8*60*m
    let today=Date(ms:now).dayKey
    for mode in [Flow.manual,.semi,.auto] {
        var doc=Document()
        try doc.apply("settings",["settings":["mode":mode.rawValue,"focus":40,"short":10,"long":20,"rounds":4] as Fields],at:now)
        var t=now
        for i in 1...4 {
            if !doc.state.timer.active {try doc.apply("start",at:t)}
            t+=40*m
            precondition(doc.settle(t-1,connected:true)==nil)
            precondition(doc.settle(t,connected:true) == .focus)
            precondition(doc.state.timer.active == (mode != .manual))
            precondition(doc.state.timer.phase == (i==4 ? .long:.short))
            if mode == .manual {try doc.apply("start",at:t)}
            t+=(i==4 ? 20:10)*m
            precondition(doc.settle(t,connected:true) != nil)
            precondition(doc.state.timer.active == (mode == .auto))
        }
        precondition(doc.state.history[today]?.cycles==1 && doc.state.history[today]?.focusMs==160*m)
        precondition(doc.state.completedInCycle==0 && doc.state.timer.phase == .focus)
    }
    var doc=Document()
    try doc.apply("start",at:now)
    try doc.apply("pause",at:now+5444)
    precondition(doc.state.timer.remaining==25*m-5444)
    try doc.apply("start",at:now+60*m)
    try doc.apply("settings",["settings":["focus":1]],at:now+61*m)
    precondition(doc.state.timer.deadline==now+85*m-5444)
    try doc.apply("reset",at:now+61*m)
    try doc.apply("skip",at:now+61*m)
    try doc.apply("phase",["phase":"long"],at:now+61*m)
    try doc.apply("skip",at:now+61*m)
    precondition(doc.state.history[today]?.focusMs==65444 && doc.state.history[today]?.count==0)
    try doc.apply("start",at:now+62*m)
    let old=doc.state.timer.runId!
    try doc.apply("settings",["settings":["focus":30],"applyNow":true,"runId":old],at:now+62*m+300)
    precondition(doc.state.timer.deadline==now+92*m+300)
    rejected{try doc.apply("settings",["settings":["focus":31],"applyNow":true,"runId":old],at:now+63*m)}
    let nextDay=Date.local.startOfDay(for:Date(ms:now)).shifted(1)
    let midnight=nextDay.timeIntervalSince1970*1000
    doc=Document()
    try doc.apply("start",at:midnight-10*m)
    try doc.apply("pause",at:midnight-7*m)
    try doc.apply("start",at:midnight-2*m)
    precondition(doc.settle(midnight+50*60*m,connected:false) == .focus)
    precondition(doc.state.history[today]?.focusMs==5*m && doc.state.history[nextDay.dayKey]?.focusMs==20*m)
    precondition(doc.settle(midnight+51*60*m,connected:true)==nil && !doc.state.timer.active)
    doc=Document()
    try doc.apply("start",at:now)
    doc.settle(now+25*m,connected:true)
    try doc.apply("settings",["settings":["rounds":2]],at:now+26*m)
    precondition(doc.state.rounds==4 && doc.state.settings.rounds==2)
    for invalid in [["focus":0],["rounds":21],["short":181],["long":-1]] {
        rejected {try doc.apply("settings",["settings":invalid],at:now)}
    }
    print("三种模式、大小循环、延迟结算、跨天暂停、时长重设与冲突通过。")
}

private func checkTasks()throws {
    let now=Date.milliseconds,today=Date(ms:now).dayKey
    var doc=Document()
    func act(_ type:String,_ args:Fields=[:])throws{try doc.apply(type,args,at:now)}
    try act("add",["items":[["name":"组"],["name":"其他"]]])
    let root=doc.state.tasks[0].id,other=doc.state.tasks[1].id
    try act("move",["id":root,"to":1])
    precondition(doc.state.tasks[0].id==other)
    try act("add",["parentId":root,"items":[["name":"小组"]]])
    let sub=doc.state.tasks.last!.id
    try act("add",["parentId":sub,"items":[["name":"甲"],["name":"乙"]]])
    let a=doc.state.tasks[3].id,b=doc.state.tasks[4].id
    try act("plan",["id":root,"planned":true])
    try act("fold",["id":root])
    try act("done",["id":a,"done":true])
    precondition(doc.state.history[today]?.goals==1 && doc.state.history[today]?.totalMs==0)
    try act("select",["id":b]);try act("start")
    try act("done",["id":b,"done":true])
    precondition(doc.state.history[today]?.goals==2 && doc.state.selectedId==nil)
    try act("select",["id":other])
    doc.settle(doc.state.timer.deadline!,connected:true)
    precondition(doc.state.tasks[4].pomos==1 && doc.state.tasks[0].pomos==0)
    try act("done",["id":other,"done":true])
    precondition(doc.state.history[today]?.goals==3)
    try act("done",["id":other,"done":false])
    try act("archiveDone")
    precondition(doc.state.tasks[1].stored)
    try act("restore",["id":root])
    try act("done",["id":b,"done":false])
    precondition(doc.state.history[today]?.goals==1 && !doc.state.tasks[1].done)
    rejected{try act("relocate",["id":root,"parentId":a])}
    try act("relocate",["id":b,"parentId":sub,"beforeId":a])
    try act("delete",["id":root]);try act("undo")
    precondition(doc.state.tasks[3].id==b && doc.trash.isEmpty)
    try act("edit",["id":a,"name":"新甲","target":3])
    try act("edit",["id":a,"name":"甲","target":4,"expected":["name":"甲","target":3] as Fields])
    precondition(doc.state.tasks[4].name=="新甲" && doc.state.tasks[4].target==4)
    rejected{try act("edit",["id":a,"name":"错","expected":["name":"甲","target":4] as Fields])}
    try act("note",["date":today,"note":"备注"])
    rejected{try act("note",["date":today,"note":"覆盖","expected":""])}
    rejected{try act("event",["date":"2026-02-31","title":"不存在"])}
    try act("event",["date":today,"title":"会议","time":"10:35"])
    let first=doc.state.history[today]!.events!.first!
    try act("event",["date":today,"id":first.id,"title":"新标题","expected":first.version])
    rejected{try act("deleteEvent",["id":first.id,"date":today,"expected":first.version])}
    try act("deleteEvent",["id":first.id,"date":today,"expected":doc.state.history[today]!.events![0].version])
    let yesterday=doc.state.history[today]!.completed!.first{$0.id==a}!.name
    try doc.apply("done",["id":a,"done":false],at:now+86400000)
    precondition(doc.state.history[today]?.goals==1 && yesterday.hasSuffix("甲"))
    var nodes=[Todo]()
    for i in 0..<5000 {
        let parent:String? = i==0 ? nil : String(i-1)
        nodes.append(Todo(id:String(i),name:"x",parentId:parent,target:0,pomos:1,done:false))
    }
    let deep=TaskTree(nodes)
    precondition(deep.info["0"]?.total==5000 && deep.branch("0").count==5000)
    print("任务树、归档、排序、撤销、编辑冲突、事件版本与不重复计数通过。")
}

func verifyEngine(in folder:URL)async throws {
    try checkClock();try checkTasks()
    let url=folder.appendingPathComponent("store")
    let db=try Database(url)
    let engine=try Engine(db)
    let initial=try await engine.open()
    let token=UUID().uuidString,day=Date().dayKey
    let fields:Fields=["token":token,"day":day,"refs":[String:String](),"plan":try JSONSerialization.jsonObject(with:Data(AssistantChat.example.utf8))]
    let request=try payload("assistantApply",0,fields)
    let (denied,_)=await engine.webRequest(request)
    precondition(denied==400)
    var invalid=fields
    invalid["plan"]=["actions":[["op":"add","name":"A","id":"n1"],["op":"delete","id":"t22"]]]
    do {_=try await engine.execute(payload("assistantApply",0,invalid),from:.native);fatalError()} catch {}
    let one=try await engine.execute(request,from:.native)
    precondition(one.revision==1 && one.tasks.count==3 && one.settings.focus==40 && one.history[day]?.planned?.count==1)
    let sameTask=one.tasks[0]
    let noEdit = try EditBatch(actions:[["op":"edit","id":"t1","name":sameTask.name]],context:AssistantContext(one),request:"改名")
    let unchanged:Fields=["token":UUID().uuidString,"day":day,"refs":["t1":sameTask.id],"plan":try noEdit.fields]
    var directory=Document()
    let oldPages=[2,14,26,45],newPages=[3,20,43,69]
    directory.state.tasks=oldPages.enumerated().map{index,page in
        Todo(id:"section-\(index)",name:"6.\(index+1)（第\(page)页）",target:0,pomos:0,done:index==0)
    }
    let sectionRefs=Dictionary(uniqueKeysWithValues:directory.state.tasks.enumerated().map{("t\($0.offset+1)",$0.element.id)})
    let edits:[Fields]=newPages.enumerated().map{index,page in
        ["op":"edit","id":"t\(index+1)","name":"6.\(index+1)（第\(page)页）"]
    }
    func update() throws -> Fields {
        let batch = try EditBatch(actions: edits,context: AssistantContext(directory.state),request:"更新页码")
        return ["day":day,"refs":sectionRefs,"plan":try batch.fields]
    }
    let receipt=try directory.applyPlan(update(),now:Date.milliseconds)
    precondition(receipt.changes.count==4 && directory.state.tasks[0].done)
    precondition(directory.state.tasks.map(\.name)==edits.map{$0["name"] as! String})
    let repeatReceipt=try directory.applyPlan(update(),now:Date.milliseconds)
    precondition(repeatReceipt.changes.isEmpty)
    let noChange=try await engine.execute(payload("assistantApply",1,unchanged),from:.native)
    precondition(noChange.revision==one.revision && noChange.assistantReceipt?.changes.isEmpty==true)
    let (stale,_)=await engine.webRequest(try payload("pause",0))
    precondition(stale==409)
    let after=try await engine.execute(payload("assistantUndo",1,["token":token]),from:.native)
    precondition(after.tasks.isEmpty && after.history.isEmpty && after.settings==initial.settings)
    let repeated = try await engine.execute(payload("assistantApply",2,fields),from:.native)
    precondition(repeated.replayed == true && repeated.revision == 2 && repeated.tasks.isEmpty)
    var nextBatch = fields
    let nextToken = UUID().uuidString
    nextBatch["token"] = nextToken
    _=try await engine.execute(payload("assistantApply",2,nextBatch),from:.native)
    _=try await engine.execute(payload("select",3,["id":NSNull()]),from:.web)
    do {_=try await engine.execute(payload("assistantUndo",4,["token":nextToken]),from:.native);fatalError()} catch {}
    let onDisk=try db.read()
    precondition(onDisk?.state.revision==4 && onDisk?.state.tasks.count==3)
    rejected{_ = try Database(url)}
    let backup=url.appendingPathComponent("Backups/daily-"+day+".sqlite")
    let bytes=try Data(contentsOf:backup)
    db.backupIfDue()
    let same=try Data(contentsOf:backup)
    precondition(bytes==same)
    db.backupIfDue(now:Date().shifted(30))
    precondition(!FileManager.default.fileExists(atPath:backup.path))
    let broken=folder.appendingPathComponent("broken")
    try FileManager.default.createDirectory(at:broken,withIntermediateDirectories:true)
    let bad=broken.appendingPathComponent(Database.filename)
    let badData=Data("not a database".utf8)
    try badData.write(to:bad)
    rejected{_ = try Database(broken)}
    let preserved=try Data(contentsOf:bad)
    precondition(preserved==badData)
    print("SQLite 单实例、损坏保护、每日备份轮换、AI 原子写入和撤销通过。")
    try await checkWeb(engine)
    await engine.shutdown()
}
