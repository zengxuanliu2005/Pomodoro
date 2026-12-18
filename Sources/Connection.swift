import AppKit
import SwiftUI
import UserNotifications
import PlanTransport

@MainActor final class Store: ObservableObject {
    static let shared=Store(config:.app)
    let config:Configuration
    let focus:FocusManager
    let assistant=AssistantChat()
    private(set) var planResult:Snapshot?
    @Published var state=Snapshot()
    @Published var connected=false
    @Published var problem:String?
    @Published var message:String?
    @Published var immersive=false
    @Published var notificationStatus="未检查"
    @Published var actionError:String?
    private var busy=false
    private var monitor:Task<Void,Never>?
    private var clock:Task<Void,Never>?
    private var feedback:Task<Void,Never>?
    private var lastSound = -1
    private var alertsOn=false
    private var engine:Engine?
    private var webServer:LocalWeb?
    private var activity:NSObjectProtocol?
    private var wakeObserver:NSObjectProtocol?
    private var stopping=false

    init(config:Configuration) {
        self.config=config
        focus=FocusManager(directory:config.root)
    }

    func start() {
        guard monitor==nil,!stopping else{return}
        problem=nil
        monitor=Task {
            do {
                let db=try Database(config.root)
                let core=try Engine(db)
                let initial=try await core.open()
                guard !stopping else{return}
                try focus.attach(db)
                engine=core
                focus.startMonitoring()
                refreshAlerts()
                connected=true
                receive(initial)
                wakeObserver=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main){ [weak self] _ in
                    Task { @MainActor in self?.schedule(immediate:true) }
                }
                for await snapshot in core.updates {
                    if stopping {return}
                    receive(snapshot)
                    if let webServer,await webServer.running,let data=try? snapshot.browserData() {
                        await webServer.broadcast(data)
                    }
                }
            } catch {
                problem=(error as? LocalFailure)?.errorDescription ?? "本机数据无法加载，原文件已保留。请检查数据目录或备份。"
                monitor=nil
            }
        }
    }
    func retry(){start()}
    func stop()async {
        stopping=true
        connected=false
        assistant.cancel()
        if let observer=wakeObserver {NSWorkspace.shared.notificationCenter.removeObserver(observer)}
        clock?.cancel();monitor?.cancel()
        if let activity {ProcessInfo.processInfo.endActivity(activity);self.activity=nil}
        focus.stopMonitoring()
        await engine?.shutdown()
        await webServer?.close(permanent:true)
    }

    private func schedule(immediate:Bool=false) {
        clock?.cancel()
        guard let engine,!stopping else{return}
        clock=Task {
            var first=immediate
            while !Task.isCancelled {
                do {
                    let t=state.timer
                    let delay:Double
                    if first {delay=0;first=false}
                    else if let end=t.deadline,t.active {delay=min(10000,max(10,end-Date.milliseconds))}
                    else {delay=60000}
                    try await Task.sleep(for:.milliseconds(delay))
                    let snapshot=try await engine.tick()
                    if snapshot.revision>state.revision {receive(snapshot)}
                } catch {
                    if Task.isCancelled {return}
                    say("保存进度失败，将自动重试。")
                    try? await Task.sleep(for:.seconds(4))
                }
            }
        }
    }
    func receive(_ next:Snapshot) {
        guard !stopping,next.revision>=state.revision else{return}
        let reschedule=clock==nil || state.timer != next.timer
        if next.backupError==true && state.backupError != true {say("自动备份失败，请检查数据目录。")}
        state=next
        focus.observe(next)
        if next.timer.active && activity==nil {
            activity=ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep,reason:"番茄钟计时")
        } else if !next.timer.active,let activity {
            ProcessInfo.processInfo.endActivity(activity);self.activity=nil
        }
        if reschedule {schedule()}
        if let ended=next.ended,next.revision>lastSound {
            lastSound=next.revision
            let text=ended.title+"结束，"+(next.timer.active ? "已开始":"准备开始")+next.timer.phase.title
            say(text)
            if next.playAlert==true {notify(text,id:"phase-\(next.revision)",sound:next.settings.sound)}
        }
    }
    func say(_ text:String) {
        feedback?.cancel();message=text
        feedback=Task {
            try? await Task.sleep(for:.seconds(4))
            if !Task.isCancelled {message=nil}
        }
    }
    @discardableResult
    func perform(_ type:String,_ values:Fields=[:],revision:Int?=nil)async->Bool {
        guard let engine,connected,!busy else {
            actionError=connected ? "正在保存另一项操作，请稍后再试。":"正在加载本机数据。"
            say(actionError!);return false
        }
        busy=true;actionError=nil
        defer {busy=false}
        var action=values
        action["type"]=type;action["revision"]=revision ?? state.revision
        do {
            let data=try JSONSerialization.data(withJSONObject:action)
            let result=try await engine.execute(data,from:.native)
            if type=="assistantApply" {planResult=result}
            if result.revision>state.revision {receive(result)}
            return true
        } catch {
            if let conflict=error as? Outdated {receive(conflict.state)}
            actionError=error.localizedDescription
            say(error.localizedDescription)
            return false
        }
    }
    func send(_ type:String,_ values:Fields=[:],revision:Int?=nil) {
        let seen=revision ?? state.revision
        Task {await perform(type,values,revision:seen)}
    }
    func toggle(){send(state.timer.active ? "pause":"start")}
    func web(){
        guard let engine,connected,let resources=Bundle.main.resourceURL else{return}
        if webServer==nil {
            webServer=LocalWeb(assets:resources.appendingPathComponent("Web")){data in await engine.webRequest(data)}
        }
        guard let webServer else{return}
        Task {
            do {
                let link=try await webServer.open()
                if let chrome=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.google.Chrome") {
                    _ = try await NSWorkspace.shared.open([link],withApplicationAt:chrome,configuration:NSWorkspace.OpenConfiguration())
                } else if !NSWorkspace.shared.open(link){throw LocalFailure("无法打开浏览器。")}
            } catch {say("网页版未能打开，原生计时仍然可用。")}
        }
    }
    func refreshAlerts() {
        #if !UNIT_TEST && !PREVIEW
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            alertsOn = status == .authorized || status == .provisional
            notificationStatus = alertsOn ? "已允许" : (status == .denied ? "未允许，请在系统设置中开启" : "尚未启用")
        }
        #else
        notificationStatus = "测试中不申请权限"
        #endif
    }
    func enableAlerts() {
        #if !UNIT_TEST && !PREVIEW
        Task {
            do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])
                refreshAlerts()
            } catch {notificationStatus = error.localizedDescription}
        }
        #endif
    }
    private func notify(_ text:String,id:String,sound:Bool) {
        #if !UNIT_TEST && !PREVIEW
        if alertsOn {
            let content = UNMutableNotificationContent()
            content.title = "番茄钟"
            content.body = text
            if sound {content.sound = .default}
            let req = UNNotificationRequest(identifier:id,content:content,trigger:nil)
            Task {
                do { try await UNUserNotificationCenter.current().add(req) }
                catch { if sound { NSSound(named:"Glass")?.play() } }
            }
        } else if sound { NSSound(named:"Glass")?.play() }
        #endif
    }
}
