import SwiftUI
import Foundation

struct Configuration {
    let root:URL
    static var app:Self {
        #if PREVIEW || UNIT_TEST
        return Self(root:Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("PreviewState"))
        #else
        return Self(root:FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Pomodoro",isDirectory:true))
        #endif
    }
}
enum Phase: String, Codable, CaseIterable {
    case focus, short, long
    var title: String {
        switch self { case .focus: "专注"; case .short: "短休"; case .long: "长休" }
    }
    var icon: String {
        switch self { case .focus: "timer"; case .short: "cup.and.saucer"; case .long: "sofa" }
    }
    var tint: Color { self == .focus ? .tomato : .leaf }
}
extension Color {
    static let tomato = Color(red: 0.89, green: 0.25, blue: 0.19)
    static let leaf = Color(red: 0.14, green: 0.53, blue: 0.37)
    static let paper = Color(nsColor: .controlBackgroundColor)
    static let rule = Color.primary.opacity(0.095)
}
enum Flow: String, Codable, CaseIterable {
    case manual, semi, auto
    var label: String {
        switch self { case .manual: "手动模式"; case .semi: "半自动模式"; case .auto: "全自动模式" }
    }
    var explanation: String {
        switch self {
        case .manual: "每段结束后等你开始。"
        case .semi: "专注后自动休息，休息结束后等你开始。"
        case .auto: "专注与休息连续进行，直到暂停或重置。"
        }
    }
}
struct Preferences: Codable, Equatable {
    var focus = 25, short = 5, long = 15, rounds = 4
    var mode = Flow.semi
    var sound = true, dark = false
    var dictionary: [String:Any] {
        ["focus":focus,"short":short,"long":long,"rounds":rounds,"mode":mode.rawValue,"sound":sound,"dark":dark]
    }
    var cycleMinutes: Int { focus * rounds + short * (rounds - 1) + long }
    func minutes(_ phase: Phase) -> Int {
        switch phase { case .focus: focus; case .short: short; case .long: long }
    }
}
struct Assignment: Codable, Equatable { var id: String?; var name: String }
struct Countdown: Codable, Equatable {
    var phase = Phase.focus
    var status = "idle"
    var duration: Double = 1500000
    var remaining: Double = 1500000
    var creditedMs:Double?
    var deadline: Double?
    var runId: String?
    var owner: Assignment?
    var active: Bool { status == "running" }
    var isFocus: Bool { active && phase == .focus }
    func uncredited(on day:Date, now:Date)->Double {
        guard phase == .focus, status != "idle" else {return 0}
        let elapsed=duration-left(now)-(creditedMs ?? 0)
        guard elapsed>0, let range=Date.local.dateInterval(of:.day,for:day) else {return 0}
        let current=now.timeIntervalSince1970*1000
        let end=active ? min(current,deadline ?? current):current
        return max(0,min(end,range.end.timeIntervalSince1970*1000)-max(end-elapsed,range.start.timeIntervalSince1970*1000))
    }
    var toggleText: String { active ? "暂停" : (status == "paused" ? "继续" : "开始") + phase.title }
    func left(_ now: Date) -> Double {
        guard active, let deadline else { return remaining }
        return min(duration,max(0, deadline-now.timeIntervalSince1970*1000))
    }
    func display(_ date: Date) -> String {
        let seconds = Int(ceil(left(date)/1000))
        return String(format:"%02d:%02d",seconds/60,seconds%60)
    }
}
struct Todo: Codable, Identifiable {
    let id: String
    var name: String
    var parentId: String?
    var target: Int
    var pomos: Int
    var done: Bool
    var archived: Bool?
    var collapsed: Bool?
    var stored: Bool { archived == true }
}
struct Completed: Codable { var id: String; var name: String; var time: Double; var leaf: Bool? }
struct Interruption: Codable { var seconds:Int; var id:String?; var name:String?; var end:Double?; var reason:String? }
struct PriorSession:Codable {var id:String?;var name:String;var minutes:Double;var end:Double}
struct EventItem: Codable, Identifiable {
    var id: String
    var title: String
    var time: String
    var detail: String
    var version: String
}
struct DayInfo: Codable {
    var count = 0
    var focusMs: Double = 0
    var cycles = 0
    var planned: [Assignment]?
    var completed: [Completed]?
    var sessions:[PriorSession]?
    var interruptions: [Interruption]?
    var events: [EventItem]?
    var note: String?
    var totalMs:Double { focusMs + Double(interruptions?.reduce(0){$0+$1.seconds} ?? 0)*1000 }
    var finished:[Completed] { (completed ?? []).filter { $0.leaf != false } }
    var goals:Int { finished.count }
    var minutesText:String { minuteLabel(totalMs) }
}
func minuteLabel(_ ms:Double)->String {
    ms>0 && ms<60000 ? "<1" : String(Int(ms/60000))
}
struct Snapshot: Codable {
    struct Receipt: Codable { let added:[String:String]; let changes:[String] }
    var now:Double?
    var assistantReceipt:Receipt?
    var replayed: Bool?
    var version = 1
    var revision = -1
    var settings = Preferences()
    var timer = Countdown()
    var tasks: [Todo] = []
    var history: [String:DayInfo] = [:]
    var completedInCycle = 0
    var cycleRounds: Int?
    var selectedId: String?
    var canUndo: Bool?
    var backupDate: String?
    var backupError: Bool?
    var ended: Phase?
    var playAlert: Bool?
    var selected: Todo? { tasks.first { $0.id == selectedId } }
    var rounds: Int { cycleRounds ?? settings.rounds }
    var round: Int { timer.phase == .long ? rounds : min(rounds,completedInCycle + (timer.phase == .focus ? 1 : 0)) }
    func day(_ date:Date,now:Date=Date())->DayInfo {
        var value=history[date.dayKey] ?? DayInfo()
        value.focusMs+=timer.uncredited(on:date,now:now)
        return value
    }
    var dialTask:String? {
        guard timer.status != "idle" else {return selected?.name}
        guard let id=timer.owner?.id else{return nil}
        return tasks.first{$0.id==id && !$0.done}?.name
    }
}
extension Date {
    static var local: Calendar {
        var c = Calendar(identifier:.gregorian)
        c.timeZone = .autoupdatingCurrent
        c.firstWeekday = 2
        return c
    }
    var dayKey: String {
        let parts = Self.local.dateComponents([.year,.month,.day], from:self)
        return String(format:"%04d-%02d-%02d",parts.year!,parts.month!,parts.day!)
    }
    func shifted(_ n: Int, by unit: Calendar.Component = .day) -> Date {
        Self.local.date(byAdding:unit,value:n,to:self) ?? self
    }
    var shortName: String { "\(Self.local.component(.month,from:self))月\(Self.local.component(.day,from:self))日" }
    var weekday: String { ["日","一","二","三","四","五","六"][Self.local.component(.weekday,from:self)-1] }
    var clock: String {
        let c = Self.local.dateComponents([.hour,.minute],from:self)
        return String(format:"%02d:%02d",c.hour!,c.minute!)
    }
    func period(weekly: Bool) -> [Date] {
        let cal = Self.local
        let start = cal.dateInterval(of:weekly ? .weekOfYear : .month, for:self)!.start
        let days = weekly ? 7 : cal.range(of:.day,in:.month,for:self)!.count
        return (0..<days).map { start.shifted($0) }
    }
}
enum ListScope: String, CaseIterable { case all = "全部任务", planned = "今日计划", archive = "已归档" }
struct TreeRow: Identifiable {
    var task: Todo
    var id: String { task.id }
    var depth = 0, leaves = 0, finished = 0, total = 0, target = 0, size = 1
    var hasChildren = false
    var planned = false
}
struct TaskTree {
    var tasks: [String:Todo] = [:]
    var children: [String:[String]] = [:]
    var info: [String:TreeRow] = [:]
    var order: [String] = []
    init(_ list: [Todo], plans: [Assignment] = []) {
        let planned = Set(plans.compactMap(\.id))
        for item in list {
            tasks[item.id] = item
            children[item.parentId ?? "",default:[]].append(item.id)
        }
        var stack = Array((children[""] ?? []).reversed())
        var seen = Set<String>()
        while let id = stack.popLast(),seen.insert(id).inserted {
            order.append(id)
            stack.append(contentsOf:(children[id] ?? []).reversed())
        }
        for id in order.reversed() {
            guard let task = tasks[id] else {continue}
            let kids = children[id] ?? []
            var row = TreeRow(task:task, total:task.pomos, planned:planned.contains(id))
            if kids.isEmpty { row.leaves = 1; row.finished = task.done ? 1 : 0 }
            for child in kids {
                guard let item = info[child] else {continue}
                row.leaves += item.leaves; row.finished += item.finished
                row.total += item.total; row.target += item.target; row.size += item.size
            }
            if task.target > 0 { row.target = task.target }
            info[id] = row
        }
    }
    func path(_ id: String) -> [String] {
        var result:[String] = []
        var current: String? = id
        while let next = current, let task = tasks[next], result.count < tasks.count {
            result.append(next)
            current = task.parentId
        }
        return result
    }
    func label(_ id: String) -> String { path(id).reversed().compactMap { tasks[$0]?.name }.joined(separator:" › ") }
    func rows(_ scope: ListScope) -> [TreeRow] {
        var included = Set<String>(),visible: [String:Int] = [:], rows: [TreeRow] = []
        for id in order {
            guard let row = info[id] else {continue}
            if scope == .archive ? row.task.stored : (!row.task.stored && (scope == .all || row.planned || included.contains(row.task.parentId ?? ""))) { included.insert(id) }
        }
        for id in order where included.contains(id) {
            guard var row = info[id] else {continue}
            if let parent = row.task.parentId, included.contains(parent) {
                guard let d = visible[parent], tasks[parent]?.collapsed != true else {continue}
                row.depth = d+1
            }
            visible[id] = row.depth
            row.hasChildren = children[id]?.contains(where:included.contains) ?? false
            rows.append(row)
        }
        return rows
    }
}
