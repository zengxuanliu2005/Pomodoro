import AppKit
import SwiftUI

@MainActor final class FocusManager:ObservableObject {
    @Published var preferences=FocusPreferences()
    @Published var current:FocusScene?
    @Published var warning:String?
    @Published var apps:[InstalledApp]=[]
    @Published var report:SystemReport?
    @Published var activity:[String:[String:Usage]]=[:]
    @Published var scanning=false
    @Published var reading=false
    @Published var readStatus:String?
    @Published var passes:[String:Date]=[:]
    @Published var systemStatus="未启用系统静音"
    private var listeners:[NSObjectProtocol]=[]
    private var heartbeat:Timer?
    private var sleeping=false
    private var tickAt=Date()
    private var currentApp:String?
    private var lastFlush=Date()
    private var first=true
    private var runID:String?
    private var frozen:FocusScene?
    private var released=false
    private var deadline:Double?
    private var blockedPanel:NSPanel?
    private var lastPrompt:[String:Date]=[:]
    private var hidden:[String:NSRunningApplication]=[:]
    private var connected=false
    let directory:URL
    private let integration:FocusShortcuts
    var needsCleanup:Bool { integration.working || integration.owned != nil }

    private var database:Database?
    init(directory:URL) {
        self.directory=directory
        integration=FocusShortcuts(directory:directory)
        integration.onChange = { [weak self] text in self?.systemStatus=text }
    }
    func attach(_ database:Database)throws {
        let prefs=try database.loadPrivate("scenes",FocusPreferences.self) ?? FocusPreferences()
        let usage=try database.loadPrivate("usage",[String:[String:Usage]].self) ?? [:]
        let counts=try database.loadPrivate("notification-counts",SystemReport.self)
        self.database=database
        preferences=prefs;activity=usage;report=counts
    }
    @discardableResult
    private func write<T:Encodable>(_ value:T,_ name:String) -> Bool {
        guard let database else{return false}
        do {try database.savePrivate(value,name);return true}
        catch {warning="专注环境未能保存，请检查本机数据目录。";return false}
    }
    func save(_ next:FocusPreferences) {
        if next.scenes.contains(where:{$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}){
            warning="请输入场景名称";return
        }
        let previousTracking=preferences.track
        guard write(next,"scenes") else{return}
        preferences=next
        if previousTracking && !next.track {flush()}
        if previousTracking != next.track {tickAt=Date();currentApp=nil}
    }
    func assign(_ scene:String?,to id:String){
        var next=preferences
        next.assignments[id]=scene
        save(next)
    }
    func resolved(id:String?,items:[Todo])->FocusScene? {preferences.resolved(id:id,items:items)}
    func loadApps(force:Bool=false) {
        guard !scanning, force || apps.isEmpty else{return}
        scanning=true
        Task {
            let list = await Task.detached(priority:.utility){InstalledApp.catalog()}.value
            apps=list
            scanning=false
        }
    }
    func recent(_ id:String) -> Usage {
        (0...6).reduce(into:Usage()){acc,n in
            guard let row=activity[Date().shifted(-n).dayKey]?[id] else{return}
            acc.seconds+=row.seconds;acc.switches+=row.switches
        }
    }
    func clearStatistics() {
        if write([String:[String:Usage]](),"usage") {activity=[:];tickAt=Date()}
        let blank:SystemReport?=nil
        if write(blank,"notification-counts"){report=nil;readStatus=nil}
    }
    func readStatistics() {
        guard !reading else{return}
        reading=true;readStatus="正在核对系统统计…"
        Task {
            defer{reading=false}
            do{
                let data=try await ScreenReader.week()
                if write(data,"notification-counts"){
                    report=data
                    readStatus=data.discrepancy ? "已读取，分项与总数有差额。" : "本周各日分项已核对。"
                }
            }catch{readStatus=error.localizedDescription}
        }
    }
    func startMonitoring(){
        guard listeners.isEmpty else{return}
        let workspace=NSWorkspace.shared.notificationCenter
        listeners.append(workspace.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main){[weak self] _ in
            Task { @MainActor in self?.sample() }
        })
        for name in [NSWorkspace.willSleepNotification,NSWorkspace.screensDidSleepNotification,NSWorkspace.sessionDidResignActiveNotification] {
            listeners.append(workspace.addObserver(forName:name,object:nil,queue:.main){[weak self] _ in
                Task { @MainActor in self?.sleeping=true;self?.currentApp=nil;self?.dismissPrompt();self?.flush() }
            })
        }
        for name in [NSWorkspace.didWakeNotification,NSWorkspace.screensDidWakeNotification,NSWorkspace.sessionDidBecomeActiveNotification] {
            listeners.append(workspace.addObserver(forName:name,object:nil,queue:.main){[weak self] _ in
                Task { @MainActor in self?.wake() }
            })
        }
        heartbeat=Timer.scheduledTimer(withTimeInterval:2,repeats:true){[weak self] _ in Task{ @MainActor in self?.sample() }}
        sample()
    }
    private func wake(){
        tickAt=Date()
        sleeping=false
        sample()
    }
    func stopMonitoring(){
        heartbeat?.invalidate()
        listeners.forEach{NSWorkspace.shared.notificationCenter.removeObserver($0)}
        listeners=[]
        disconnected()
        flush()
    }
    private func flush(){
        if !activity.isEmpty {write(activity,"usage")}
        lastFlush=Date()
    }
    func observe(_ state:Snapshot){
        connected=true
        let t=state.timer
        defer{first=false}
        if t.runId != runID {
            endRules()
            frozen=resolved(id:t.owner?.id,items:state.tasks)
            runID=t.runId
            // Never start restrictions halfway through an existing session on launch.
            released=first && t.runId != nil
        }
        guard t.isFocus,!released,let scene=frozen else {endRules();return}
        if current==nil || deadline != t.deadline {begin(scene,timer:t)}
    }
    func applyThisRound(_ state:Snapshot) {
        guard connected,state.timer.isFocus else{return}
        released=false
        frozen=resolved(id:state.timer.owner?.id,items:state.tasks)
        runID=state.timer.runId
        endRules()
        if let scene=frozen {begin(scene,timer:state.timer)}
    }
    func releaseRound(){released=true;endRules()}
    func disconnected(){
        connected=false
        if current != nil {released=true}
        endRules()
    }
    private func begin(_ scene:FocusScene,timer:Countdown){
        guard let end=timer.deadline,end>Date().timeIntervalSince1970*1000 else{return}
        current=scene;deadline=end
        if scene.systemFocus {integration.request(.init(name:scene.name,end:Date(timeIntervalSince1970:end/1000)))}
        sample()
    }
    private func endRules(){
        guard current != nil || blockedPanel != nil else{return}
        if current?.systemFocus == true {integration.request(nil)}
        current=nil;deadline=nil;passes=[:];lastPrompt=[:]
        dismissPrompt()
        for app in hidden.values where app.isHidden {_ = app.unhide()}
        hidden.removeAll()
    }
    func bypass(_ id:String) {
        guard current?.restricts(id)==true else{return}
        passes[id]=Date().addingTimeInterval(300)
        lastPrompt.removeValue(forKey:id)
        dismissPrompt()
        if let app=hidden.removeValue(forKey:id),app.isHidden {_=app.unhide()}
    }
    func dismissPrompt(){blockedPanel?.orderOut(nil);blockedPanel=nil}
    private func sample(){
        let now=Date()
        defer{tickAt=now}
        if let end=deadline,now.timeIntervalSince1970*1000>=end {endRules()}
        guard !sleeping, preferences.track || current != nil else{return}
        let app=NSWorkspace.shared.frontmostApplication
        let id=app?.activationPolicy == .regular ? app?.bundleIdentifier:nil
        if preferences.track {
            let elapsed=now.timeIntervalSince(tickAt)
            let idle=CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:CGEventType(rawValue:UInt32.max) ?? .mouseMoved)
            if elapsed>=0 && elapsed<10 && idle<300,let prior=currentApp,prior != Bundle.main.bundleIdentifier {
                let day=now.dayKey
                let part=min(elapsed,now.timeIntervalSince(Date.local.startOfDay(for:now)))
                activity[day,default:[:]][prior,default:Usage()].seconds+=part
                if part<elapsed {activity[tickAt.dayKey,default:[:]][prior,default:Usage()].seconds+=elapsed-part}
            }
            if let id,let prev=currentApp,id != prev,id != Bundle.main.bundleIdentifier {
                activity[now.dayKey,default:[:]][id,default:Usage()].switches+=1
            }
            if now.timeIntervalSince(lastFlush)>=60 {
                activity=activity.filter{$0.key>=now.shifted(-29).dayKey}
                flush()
            }
        }
        currentApp=id
        guard let scene=current, connected, let id,let app, scene.restricts(id),
              (passes[id] ?? .distantPast) <= now,
              now.timeIntervalSince(lastPrompt[id] ?? .distantPast) >= 15 else{return}
        #if !UNIT_TEST && !PREVIEW
        guard app.isActive,app.activationPolicy == .regular,
              app.bundleIdentifier != Bundle.main.bundleIdentifier,
              let path=app.bundleURL, path.pathExtension=="app" else{return}
        lastPrompt[id]=now
        let title=app.localizedName ?? id
        showPrompt(title,id:id,willHide:scene.hide)
        if scene.hide {
            let token=runID
            Task { [weak self,weak app] in
                try? await Task.sleep(for:.seconds(3))
                guard let self,let app, self.connected, self.runID==token,
                      self.current?.hide==true,self.current?.restricts(id)==true,
                      !self.sleeping,(self.deadline ?? 0)>Date().timeIntervalSince1970*1000,
                      (self.passes[id] ?? .distantPast)<=Date(),
                      app.isActive, !app.isHidden,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else{return}
                if app.hide() {self.hidden[id]=app}
            }
        }
        #endif
    }
    private func showPrompt(_ name:String,id:String,willHide:Bool){
        dismissPrompt()
        let view=VStack(alignment:.leading,spacing:12) {
            Label("正在专注",systemImage:"moon.stars.fill").font(.headline).foregroundStyle(Color.tomato)
            Text(willHide ? "若仍在前台，3 秒后尝试隐藏「\(name)」。" : "「\(name)」在本轮提醒名单中。")
            HStack {Button("继续专注"){self.dismissPrompt()};Button("放行 5 分钟"){self.bypass(id)}
                Button("本轮解除"){self.releaseRound()}}
        }.padding(20).frame(width:355)
        let panel=NSPanel(contentRect:NSRect(x:0,y:0,width:355,height:136),styleMask:[.nonactivatingPanel,.titled,.fullSizeContentView],backing:.buffered,defer:false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent=true
        panel.hidesOnDeactivate=false
        panel.isReleasedWhenClosed=false
        panel.level = .floating
        panel.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary]
        panel.contentView=NSHostingView(rootView:view)
        if let frame=NSScreen.screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)})?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x:frame.maxX-380,y:frame.maxY-22))
        }
        blockedPanel=panel
        panel.orderFrontRegardless()
        Task { [weak self, weak panel] in
            try? await Task.sleep(for:.seconds(12))
            if let panel, self?.blockedPanel === panel {self?.dismissPrompt()}
        }
    }
}
