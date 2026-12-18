import Foundation

struct LocalFailure:LocalizedError {
    let errorDescription:String?
    init(_ text:String){ errorDescription=text }
}

typealias Fields = [String:Any]
func require(_ ok:Bool,_ message:String = "操作参数不正确，未保存。") throws {
    if !ok {throw LocalFailure(message)}
}
func integer(_ raw:Any?,_ range:ClosedRange<Int>) throws -> Int {
    guard let n=raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
          let value=n as? Int,range.contains(value) else { throw LocalFailure("请输入范围内的整数。") }
    return value
}
func boolean(_ raw:Any?) throws -> Bool {
    guard let n=raw as? NSNumber, CFGetTypeID(n)==CFBooleanGetTypeID() else { throw LocalFailure("开关设置无效。") }
    return n.boolValue
}
func nameOf(_ value:Any?,max:Int=120)throws->String {
    guard let s=(value as? String)?.trimmingCharacters(in:.whitespacesAndNewlines), !s.isEmpty,s.utf16.count<=max else {
        throw LocalFailure("名称应为 1 到 \(max) 个字符。")
    }
    return s
}
func nullableID(_ raw:Any?) throws->String? {
    if raw == nil || raw is NSNull {return nil}
    guard let id=raw as? String,!id.isEmpty else {throw LocalFailure("无效的任务标识。")}
    return id
}
func validDay(_ s:String)->Bool {
    guard s.utf8.count==10 else{return false}
    let parts=s.split(separator:"-").compactMap{Int($0)}
    guard parts.count==3,(1...9999).contains(parts[0]),(1...12).contains(parts[1]),(1...31).contains(parts[2]),
          let d=Date.local.date(from:DateComponents(year:parts[0],month:parts[1],day:parts[2],hour:12)) else{return false}
    return d.dayKey==s
}
extension Date {
    init(ms:Double){self.init(timeIntervalSince1970:ms/1000)}
    static var milliseconds:Double {(Date().timeIntervalSince1970*1000).rounded(.down)}
}

struct Removed:Codable {let index:Int;var task:Todo}
struct Document {
    var state=Snapshot(revision:0)
    var trash=[[Removed]]()

    func validate() throws {
        let s=state,t=s.timer,p=s.settings
        try require(s.version==1 && s.revision>=0 && s.revision < Int.max-1,"不兼容的数据版本。")
        try require([p.focus,p.short,p.long].allSatisfy{ (1...180).contains($0) } && (1...20).contains(p.rounds))
        try require((1...20).contains(s.rounds) && (0..<s.rounds).contains(s.completedInCycle))
        try require(["running","paused","idle"].contains(t.status) && t.duration>0 && t.duration<=10800000 && t.remaining>0 && t.remaining<=t.duration)
        try require(!t.active || (t.deadline.map{ $0>0 && $0<253402300800000 } ?? false))
        try require((0...t.duration).contains(t.creditedMs ?? 0))
        try require(s.tasks.allSatisfy{!$0.id.isEmpty && !$0.name.isEmpty && (0...999).contains($0.target) && (0...1_000_000_000).contains($0.pomos)})
        let tree=TaskTree(s.tasks)
        try require(tree.order.count==s.tasks.count && tree.tasks.count==s.tasks.count,"任务层级或编号异常。")
        if let id=s.selectedId {try require(tree.tasks[id] != nil)}
        try require(s.history.keys.allSatisfy(validDay),"历史日期无效。")
        try require(trash.allSatisfy{$0.allSatisfy{$0.index>=0}})
    }

    private func assignment()->Assignment? {
        guard let id=state.selectedId else {return nil}
        return Assignment(id:id,name:TaskTree(state.tasks).label(id))
    }
    private mutating func start(_ now:Double) {
        if state.timer.runId==nil {
            state.timer.runId=UUID().uuidString
            if state.timer.phase == .focus {state.timer.owner=assignment()}
        }
        state.timer.status="running"
        state.timer.deadline=now+state.timer.remaining
    }
    private mutating func replace(_ phase:Phase,_ now:Double,status:String="idle") {
        let ms=Double(state.settings.minutes(phase))*60000
        state.timer=Countdown(phase:phase,duration:ms,remaining:ms)
        if status=="running" {start(now)}
        if status=="paused" {
            state.timer.status="paused";state.timer.runId=UUID().uuidString
            if phase == .focus {state.timer.owner=assignment()}
        }
    }
    // Only materialize the elapsed segment when the clock changes. The views
    // interpolate the current, as yet uncredited segment without disk writes.
    private mutating func credit(_ now:Double) {
        let t=state.timer
        guard t.phase == .focus, t.status != "idle" else {return}
        let end=t.active ? min(now,t.deadline ?? now) : now
        let elapsed=t.duration - t.left(Date(ms:now)) - (t.creditedMs ?? 0)
        guard elapsed>0 else{return}
        var cursor=end-elapsed
        while cursor<end {
            let day=Date(ms:cursor)
            let midnight=Date.local.startOfDay(for:day).shifted(1).timeIntervalSince1970*1000
            let until=midnight>cursor ? min(midnight,end):end
            state.history[day.dayKey,default:DayInfo()].focusMs+=until-cursor
            cursor=until
        }
        state.timer.creditedMs=(t.creditedMs ?? 0)+elapsed
    }

    @discardableResult mutating func settle(_ now:Double,connected:Bool)->Phase? {
        let t=state.timer
        guard t.active,let deadline=t.deadline,deadline<=now else {return nil}
        var next:Phase = .focus
        if t.phase == .focus {
            credit(deadline)
            let key=Date(ms:deadline).dayKey
            state.history[key,default:DayInfo()].count+=1
            if let id=t.owner?.id {
                if let i=state.tasks.firstIndex(where:{$0.id==id}) {state.tasks[i].pomos+=1}
                else {
                    for i in trash.indices {
                        if let j=trash[i].firstIndex(where:{$0.task.id==id}) {trash[i][j].task.pomos+=1;break}
                    }
                }
            }
            if state.cycleRounds==nil {state.cycleRounds=state.settings.rounds}
            state.completedInCycle+=1
            next = .short
            if state.completedInCycle>=state.rounds {
                state.history[key,default:DayInfo()].cycles+=1
                state.completedInCycle=0;state.cycleRounds=nil;next = .long
            }
        }
        let mode=state.settings.mode
        let automatic=mode == .auto || (mode == .semi && t.phase == .focus)
        replace(next,now,status:connected && automatic ? "running":"idle")
        return t.phase
    }

    private mutating func settings(_ a:Fields,_ now:Double) throws {
        guard let patch=a["settings"] as? Fields else {throw LocalFailure("设置格式错误。")}
        var p=state.settings
        let expected=a["expected"] as? Fields
        for (key,value) in patch {
            if let expected,let current=p.dictionary[key] as? NSObject {
                try require(current.isEqual(expected[key]) || current.isEqual(value),"设置已更新，请重新打开设置。")
            }
            switch key {
            case "focus":p.focus=try integer(value,1...180)
            case "short":p.short=try integer(value,1...180)
            case "long":p.long=try integer(value,1...180)
            case "rounds":p.rounds=try integer(value,1...20)
            case "mode":
                guard let mode=Flow(rawValue:value as? String ?? "") else {throw LocalFailure("无效的运行模式。")}
                p.mode=mode
            case "dark":p.dark=try boolean(value)
            case "sound":p.sound=try boolean(value)
            default:throw LocalFailure("未知设置项。")
            }
        }
        let reset=try boolean(a["applyNow"] ?? false)
        let t=state.timer
        if reset {
            try require(t.status != "idle" && t.runId != nil && t.runId==a["runId"] as? String,"本轮已经变化，请重新打开设置。")
            credit(now)
        }
        if state.completedInCycle>0 && state.cycleRounds==nil {state.cycleRounds=state.settings.rounds}
        state.settings=p
        if t.status=="idle" || reset {replace(t.phase,now,status:t.status)}
    }

    mutating func apply(_ type:String,_ a:Fields=[:],at now:Double)throws {
        let t=state.timer
        switch type {
        case "start":
            try require(!t.active,"计时已开始。")
            credit(now); start(now)
        case "pause":
            try require(t.active,"计时尚未开始。")
            credit(now)
            state.timer.remaining=max(1,t.left(Date(ms:now)))
            state.timer.deadline=nil;state.timer.status="paused"
        case "reset","skip","phase":
            let phase:Phase
            if type=="phase" {
                guard let target=Phase(rawValue:a["phase"] as? String ?? "") else {throw LocalFailure("无效阶段。")}
                if t.phase==target {return}
                phase=target
            } else if type=="skip" {phase=t.phase == .focus ? .short:.focus}
            else {phase=t.phase}
            credit(now);replace(phase,now)
        case "settings":try settings(a,now)
        case "note","event","deleteEvent":try journal(type,a)
        default:try taskAction(type,a,now)
        }
    }

    private mutating func journal(_ type:String,_ a:Fields)throws {
        guard let key=a["date"] as? String,validDay(key) else {throw LocalFailure("无效日期。")}
        var day=state.history[key] ?? DayInfo()
        if type=="note" {
            if let expected=a["expected"] as? String {try require(expected==(day.note ?? ""),"备注已更新。")}
            guard let text=a["note"] as? String,text.utf16.count<=2000 else {throw LocalFailure("备注最多 2000 字。")}
            day.note=text.trimmingCharacters(in:.whitespacesAndNewlines)
        } else {
            var list=day.events ?? []
            let id=try nullableID(a["id"])
            let index=list.firstIndex{$0.id==id}
            if id != nil || type=="deleteEvent" {
                guard let index,list[index].version==a["expected"] as? String else {throw LocalFailure("事件已更新或已删除。")}
            }
            if type=="deleteEvent",let index {list.remove(at:index)}
            else {
                guard let time=(a["time"] ?? "") as? String, let detail=(a["detail"] ?? "") as? String,
                      detail.utf16.count<=2000,time.isEmpty || (time.count==5 && time.range(of:#"^([01]\d|2[0-3]):[0-5]\d$"#,options:.regularExpression) != nil)
                else {throw LocalFailure("请检查事件时间和详情。")}
                let event=EventItem(id:id ?? UUID().uuidString,title:try nameOf(a["title"],max:100),time:time,detail:detail.trimmingCharacters(in:.whitespacesAndNewlines),version:UUID().uuidString)
                if let index {list[index]=event} else {list.append(event)}
            }
            day.events=list
        }
        state.history[key]=day
    }
}
