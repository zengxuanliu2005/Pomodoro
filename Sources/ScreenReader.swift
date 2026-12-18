import Foundation
import ApplicationServices
import AppKit

// Opt-in, user-initiated summary import. Never attach to Notification Center.
// Restrict value reads to the Notifications report's aggregate table.
enum ScreenReader {
    static func reconcile(_ rows:[(String,Int)],date:Date) throws -> StatDay {
        guard let first=rows.first, ["所有通知","全部通知","All Notifications"].contains(first.0), first.1>=0 else {
            throw LocalFailure("未能识别报表总数，已保留上次统计。")
        }
        var counts=[String:Int]()
        for (app,value) in rows.dropFirst() {
            guard !app.isEmpty,value>=0,counts[app]==nil else {throw LocalFailure("报表有重复名称或计数无效，已停止。")}
            counts[app]=value
        }
        return StatDay(key:date.dayKey,total:first.1,counts:counts)
    }
    static func openSettings(_ focus:Bool=false) {
        let pane = focus ? "com.apple.Focus-Settings.extension":"com.apple.Screen-Time-Settings.extension"
        if let url=URL(string:"x-apple.systempreferences:"+pane) { NSWorkspace.shared.open(url) }
    }
    @MainActor static func week() async throws -> SystemReport {
        #if PREVIEW || UNIT_TEST
        throw LocalFailure("预览版不访问系统统计。")
        #else
        guard AXIsProcessTrusted() else {
            throw LocalFailure("请在系统设置的“隐私与安全性 → 辅助功能”手动允许番茄钟。未授权也能正常计时。")
        }
        guard let prefs=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.systempreferences").first else {
            throw LocalFailure("请先打开屏幕使用时间的“通知次数”，显示今天的统计。")
        }
        let pid = prefs.processIdentifier
        return try await Task.detached(priority:.utility) {
            try await NotificationTable(pid:pid).readWeek()
        }.value
        #endif
    }
}

private struct NotificationTable {
    let root:AXUIElement
    let failure=LocalFailure("请打开“系统设置 → 屏幕使用时间 → 通知次数”，选择今天。报表布局不匹配时不会读取其他页面。")
    init(pid:pid_t) {
        root=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root,1.5)
    }
    func attr(_ node:AXUIElement,_ key:String)->AnyObject? {
        var value:CFTypeRef?
        guard AXUIElementCopyAttributeValue(node,key as CFString,&value) == .success else {return nil}
        return value
    }
    func string(_ e:AXUIElement,_ k:String)->String {attr(e,k) as? String ?? ""}
    func children(_ e:AXUIElement)->[AXUIElement] {attr(e,"AXChildren") as? [AXUIElement] ?? []}
    func walk(_ top:AXUIElement,depth:Int=10,limit:Int=400)->[AXUIElement] {
        var nodes=[AXUIElement]()
        var stack=[(top,0)]
        while let (item,n)=stack.popLast(), nodes.count<limit {
            nodes.append(item)
            if n<depth {
                for child in children(item).reversed(){stack.append((child,n+1))}
            }
        }
        return nodes
    }
    func portions()throws->([AXUIElement],AXUIElement) {
        guard let obj=attr(root,"AXMainWindow"),CFGetTypeID(obj)==AXUIElementGetTypeID() else{throw failure}
        let window=obj as! AXUIElement
        let areas=walk(window,depth:5,limit:180).filter{string($0,"AXIdentifier")=="notificationsView_macOS"}
        guard !areas.isEmpty else{throw failure}
        let nodes=areas.flatMap{walk($0,depth:6,limit:180)}
        guard let table=nodes.first(where:{string($0,"AXIdentifier")=="mostUsedTable"}) else{throw failure}
        return (nodes,table)
    }
    func label(_ node:AXUIElement)->String {
        let title=string(node,"AXTitle")
        return title.isEmpty ? string(node,"AXDescription"):title
    }
    func belongs(_ nodes:[AXUIElement],to date:Date)->Bool {
        nodes.contains { node in
            guard string(node,"AXRole")=="AXPopUpButton" else{return false}
            return (label(node)+string(node,"AXValue")).replacingOccurrences(of:" ",with:"").contains(date.shortName)
        }
    }
    func press(_ titles:[String],on date:Date)throws{
        let nodes=try portions().0
        guard belongs(nodes,to:date),let b=nodes.first(where:{string($0,"AXRole")=="AXButton" && titles.contains(label($0))}),
              AXUIElementPerformAction(b,kAXPressAction as CFString) == .success else{throw failure}
    }
    func day(_ date:Date)throws->StatDay {
        let (nodes,table)=try portions()
        guard belongs(nodes,to:date) else{throw failure}
        let entries=(attr(table,"AXRows") as? [AXUIElement]) ?? children(table).filter{string($0,"AXRole")=="AXRow"}
        var numbers=[(String,Int)]()
        for row in entries {
            var texts=[String]()
            for cell in walk(row,depth:4,limit:32) {
                let role=string(cell,"AXRole")
                guard ["AXStaticText","AXCell","AXRow","AXGroup"].contains(role) else{continue}
                let values=[string(cell,"AXValue"),label(cell)]
                for part in values.flatMap({$0.components(separatedBy:.newlines)}) {
                    let v=part.trimmingCharacters(in:.whitespaces)
                    if !v.isEmpty && !texts.contains(v) {texts.append(v)}
                }
            }
            guard let number=texts.compactMap({Int($0.replacingOccurrences(of:",",with:""))}).last,
                  let name=texts.first(where:{Int($0)==nil}) else {throw failure}
            numbers.append((name,number))
        }
        return try ScreenReader.reconcile(numbers,date:date)
    }
    func readWeek() async throws -> SystemReport {
        let today=Date()
        var days=[StatDay]()
        var current=today
        defer {
            if current.dayKey != today.dayKey {try? press(["今天","Today"],on:current)}
        }
        for n in 0..<7 {
            let expected=today.shifted(-n)
            if n>0 {
                try press(["返回","Previous","Back"],on:current)
                current=expected
            }
            var previous:StatDay?
            var stable:StatDay?
            for _ in 0..<8 {
                try await Task.sleep(for:.milliseconds(310))
                if let read=try? day(expected) {
                    if previous==read {stable=read; break}
                    previous=read
                }
            }
            guard let stable else{throw failure}
            days.append(stable)
        }
        guard Date().dayKey==today.dayKey else {throw failure}
        return SystemReport(days:days.reversed(),updated:Date())
    }
}
