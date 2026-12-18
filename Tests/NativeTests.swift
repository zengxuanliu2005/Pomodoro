import Foundation

@main
struct NativeTests {
    @MainActor static func main() async {
        do {try await run()}
        catch {print("测试中止",error);exit(1)}
    }
    @MainActor static func run() async throws {
        let root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath,isDirectory:true)
        let folder=URL(fileURLWithPath:CommandLine.arguments[0]).standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:folder)}
        let db=try Database(folder)
        let decoder=JSONDecoder()
        let fixture = """
        {"version":1,"revision":0,"settings":{"focus":25,"short":5,"long":15,"rounds":4,"mode":"semi","sound":true,"dark":false},
         "timer":{"phase":"focus","status":"idle","duration":1500000,"remaining":1500000},
         "tasks":[{"id":"x","name":"虚构任务","target":1,"pomos":0,"done":false}],"history":{},"completedInCycle":0}
        """
        let decoded=try decoder.decode(Snapshot.self,from:Data(fixture.utf8))
        precondition(TaskTree(decoded.tasks).order == ["x"] && decoded.assistantReceipt==nil)
        print("独立服务标识及旧数据格式解码验证通过。")
        var c=Countdown()
        let date=Date(timeIntervalSince1970:1_799_999_990)
        c.status="running";c.deadline=date.timeIntervalSince1970*1000+59001
        precondition(c.display(date)=="01:00")
        precondition(c.display(date.addingTimeInterval(62))=="00:00")
        c.status="paused";c.remaining=87000
        precondition(c.display(date.addingTimeInterval(100))=="01:27")
        precondition(Preferences().cycleMinutes==130)
        let a=Todo(id:"A",name:"父",target:0,pomos:1,done:false)
        let b=Todo(id:"B",name:"子",parentId:"A",target:0,pomos:0,done:false)
        let d=Todo(id:"D",name:"已完成",parentId:"B",target:2,pomos:2,done:true,archived:true)
        let e=Todo(id:"E",name:"进行中",parentId:"B",target:1,pomos:0,done:false)
        let tree=TaskTree([a,b,d,e],plans:[Assignment(id:"B",name:"子")])
        precondition(tree.info["A"]?.leaves==2 && tree.info["A"]?.finished==1)
        precondition(tree.info["A"]?.total==3 && tree.info["A"]?.target==3)
        precondition(tree.rows(.archive).map(\.id)==["D"])
        precondition(tree.rows(.planned).map(\.id)==["B","E"])
        precondition(tree.label("E")=="父 › 子 › 进行中")
        print("计时、活动天数、任务层级、归档与计划验证通过。")
        var snap=Snapshot()
        snap.tasks=[a,b,d,e]
        let wed=Date.local.date(from:DateComponents(year:2026,month:12,day:16))!
        var day=DayInfo()
        day.count=1;day.focusMs=1500000;day.cycles=1
        day.interruptions=[Interruption(seconds:60)]
        day.completed=[Completed(id:"a",name:"上级",time:1,leaf:false),Completed(id:"c",name:"末级",time:2,leaf:true)]
        snap.history[wed.dayKey]=day
        snap.history[wed.shifted(-6).dayKey]=day
        let report=Summary(snap,date:wed,weekly:true)
        precondition(report.days.first?.date.dayKey=="2026-12-14" && report.focusMs==26*60000 && report.goals==1)
        precondition(Summary(snap,date:wed,weekly:false).focusMs==52*60000)
        precondition(Summary(snap,date:wed,weekly:false).goals==2)
        var live=Snapshot()
        live.timer.status="running"
        live.timer.owner=Assignment(id:nil,name:"旧版未选任务")
        let midnight=Date.local.startOfDay(for:wed)
        live.timer.deadline=midnight.timeIntervalSince1970*1000+15*60000
        let moment=midnight.addingTimeInterval(120)
        precondition(live.dialTask==nil)
        precondition(live.day(wed,now:moment).totalMs==120000)
        precondition(live.day(wed.shifted(-1),now:moment).totalMs==600000)
        live.timer.status="paused";live.timer.remaining=13*60000;live.timer.creditedMs=12*60000
        precondition(live.day(wed,now:moment).totalMs==0)
        precondition(minuteLabel(1000)=="<1" && minuteLabel(60100)=="1")
        precondition(Date.local.date(from:DateComponents(year:2028,month:2,day:12))!.period(weekly:false).count==29)
        print("周月报、独立完成数、跨天专注、暂停与闰月验证通过。")
        let f=FocusManager(directory:folder)
        try f.attach(db)
        let id=f.preferences.scenes[0].id
        var prefs=f.preferences
        prefs.scenes[0].managed=["com.example.social":false,"com.apple.finder":false,"com.googlecode.iterm2":false,"com.apple.Terminal":false]
        prefs.scenes[0].notifications=["com.example.social"]
        prefs.assignments["A"]=id
        f.save(prefs)
        precondition(f.resolved(id:"E",items:snap.tasks)?.id==id)
        let rule=f.preferences.scenes[0]
        precondition(rule.restricts("com.example.social"))
        precondition(!rule.restricts("com.unknown.activity"))
        for bundle in ["com.apple.finder","com.googlecode.iterm2","com.apple.Terminal","com.apple.dock","local.pomodoro.swiftui.mac"] {
            precondition(!rule.restricts(bundle))
        }
        f.observe(snap)
        snap.timer=Countdown()
        snap.timer.owner=Assignment(id:"E",name:"进行中")
        snap.timer.status="running";snap.timer.runId="abc";snap.timer.deadline=Date().timeIntervalSince1970*1000+30000
        f.observe(snap)
        precondition(f.current?.id==id)
        f.bypass("com.example.social")
        precondition(f.passes.count==1)
        snap.timer.status="paused";f.observe(snap)
        precondition(f.current==nil && f.passes.isEmpty)
        snap.timer.status="running";f.observe(snap)
        precondition(f.current?.id==id)
        f.releaseRound();f.observe(snap)
        precondition(f.current==nil)
        let after=FocusManager(directory:folder)
        try after.attach(db)
        after.observe(snap)
        precondition(after.current==nil && after.preferences.scenes[0].id==id)
        after.applyThisRound(snap);after.disconnected()
        precondition(after.current==nil)
        print("系统豁免、场景继承、暂停、临时放行、断线及本轮解除验证通过。")
        let stat=try ScreenReader.reconcile([("所有通知",12),("某应用",4)],date:wed)
        let results=SystemReport(days:[stat],updated:date)
        precondition(results.total==12 && results.subtotal==4 && results.discrepancy)
        do { _=try ScreenReader.reconcile([("其他页面",0)],date:wed);fatalError("不应接受无效表头") }catch{}
        do { _=try ScreenReader.reconcile([("所有通知",9),("重复",1),("重复",2)],date:wed);fatalError("不应接受重复行") }catch{}
        let unknown=InstalledApp(id:"some.unknown",name:"未列出",url:root,days:0)
        precondition(results.count(unknown)==nil)
        print("统计差额、未知应用和异常报表验证通过。")
        try await verifyAssistant()
        try await verifyAssistantSafety(in:folder)
        try await verifyBatchEdits(in:folder)
        if CommandLine.arguments.contains("--vision") { try await verifyVision(in:folder) }
        try await stressEngine(in:folder)
        try await verifyEngine(in:folder)
    }
}
