import SwiftUI
import AppKit
import UserNotifications
#if UPDATES
import Sparkle
#endif

#if !UNIT_TEST && !MIGRATION
@main
struct PomodoroApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @StateObject private var model = Store.shared
    @State private var tab: Destination = .home
    @Environment(\.openWindow) private var openWindow
    #if UPDATES
    private let updates = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    #endif
    var body: some Scene {
        Window("番茄钟", id:"home") {
            ContentView(tab: $tab)
                .environmentObject(model)
                .environmentObject(model.focus)
                .environment(\.locale,Locale(identifier:"zh_CN"))
                .preferredColorScheme(model.state.settings.dark ? .dark : .light)
                .frame(minWidth:900,minHeight:620)
        }
        .defaultSize(width:1160,height:744)
        .commands {
            #if UPDATES
            CommandGroup(after: .appInfo) {
                CheckForUpdates(controller: updates)
            }
            #endif
            CommandGroup(after: .toolbar) {
                ForEach(Array(Destination.allCases.enumerated()), id: \.element) { index, destination in
                    Button(destination.rawValue) {
                        openWindow(id: "home")
                        model.immersive = false
                        tab = destination
                    }.keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                }
                Divider()
                Button(model.immersive ? "退出专注视图" : "进入专注视图") {
                    openWindow(id: "home")
                    model.immersive.toggle()
                }.disabled(tab != .home)
                Button("显示或收起 AI 助手") {
                    openWindow(id: "home")
                    model.immersive = false
                    model.assistant.open.toggle()
                }.keyboardShortcut("j", modifiers: .command)
            }
            CommandGroup(replacing: .newItem) {
                Button("在浏览器中打开") {model.web()}.keyboardShortcut("b",modifiers:[.command,.shift])
            }
        }
        Settings {
            PreferencesWindow()
                .environmentObject(model)
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .preferredColorScheme(model.state.settings.dark ? .dark : .light)
        }
        MenuBarExtra {
            MenuPanel().environmentObject(model).environmentObject(model.focus)
                .preferredColorScheme(model.state.settings.dark ? .dark : .light)
        } label: {
            MenuClock().environmentObject(model)
        }
        .menuBarExtraStyle(.window)
    }
}

#if UPDATES
private struct CheckForUpdates: View {
    let controller: SPUStandardUpdaterController
    @State private var available = false

    var body: some View {
        Button("检查更新…") { controller.checkForUpdates(nil) }
            .disabled(!available)
            .onReceive(controller.updater.publisher(for: \.canCheckForUpdates)) { available = $0 }
    }
}
#endif

@MainActor final class Delegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        Store.shared.start()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool {false}
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        let model = Store.shared
        Task {
            await model.stop()
            for _ in 0..<50 {
                if !model.focus.needsCleanup {break}
                try? await Task.sleep(for:.milliseconds(100))
            }
            sender.reply(toApplicationShouldTerminate:true)
        }
        return .terminateLater
    }
    func applicationDidBecomeActive(_ n: Notification) { Store.shared.refreshAlerts() }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner,.sound]
    }
}
#endif

extension Notification.Name {
    static let openSettings = Notification.Name("Pomodoro.ShowPreferences")
}
enum Destination: String, Identifiable, CaseIterable {
    case home="专注", calendar="日历", report="数据", focus="场景"
    var id: String {rawValue}
    var icon: String {
        switch self {
        case .home:"timer"
        case .calendar:"calendar"
        case .report:"chart.bar.xaxis"
        case .focus:"moon.stars"
        }
    }
}
extension View {
    func panel(padding:CGFloat = 22) -> some View {
        self.padding(padding)
            .background {
                RoundedRectangle(cornerRadius:20).fill(.background)
                    .shadow(color:.black.opacity(0.035),radius:12,y:5)
            }
            .overlay(RoundedRectangle(cornerRadius:20).stroke(Color.rule,lineWidth:1))
    }
    func iconLabel(_ name:String) -> some View {
        self.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
}
struct RoundControl: View {
    var symbol:String
    var title:String
    var size:CGFloat=42
    var action:()->Void
    var body:some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:size*0.41,weight:.medium))
                .frame(width:size,height:size).foregroundStyle(.secondary)
                .background(.background,in:Circle()).overlay(Circle().stroke(Color.rule))
        }.iconLabel(title)
    }
}
struct MainButton: View {
    @EnvironmentObject var store:Store
    var compact=false
    var body:some View {
        let t=store.state.timer
        Button {store.toggle()} label:{
            HStack(spacing:9){
                Image(systemName:t.active ? "pause.fill":"play.fill")
                Text(t.toggleText)
            }.font(.system(size:compact ? 14:17,weight:.semibold)).foregroundStyle(.white)
             .frame(width:compact ? 148:178,height:compact ? 40:52)
             .background(t.phase.tint,in:Capsule())
             .shadow(color:t.phase.tint.opacity(0.2),radius:6,y:3)
        }.buttonStyle(.plain).disabled(!store.connected)
    }
}
private struct NavigationRail: View {
    @Binding var tab: Destination
    @State private var hovered: String?

    var body: some View {
        VStack(spacing: 6) {
            ForEach(Destination.allCases) { item in
                Button {
                    tab = item
                } label: {
                    icon(item.icon, selected: tab == item)
                }
                .modifier(NavigationHint(name: item.rawValue, hovered: $hovered))
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
            Spacer(minLength: 12)
            SettingsLink {
                icon("gearshape", selected: false)
            }
            .modifier(NavigationHint(name: "设置", hovered: $hovered))
        }
        .buttonStyle(.plain)
        .padding(.vertical, 10)
        .frame(width: 60)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func icon(_ symbol: String, selected: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? Color.tomato : .secondary)
            .frame(width: 40, height: 40)
            .background(selected ? Color.tomato.opacity(0.12) : .clear, in: .rect(cornerRadius: 10))
            .contentShape(Rectangle())
    }
}

private struct NavigationHint: ViewModifier {
    let name: String
    @Binding var hovered: String?

    func body(content: Content) -> some View {
        content
            .accessibilityLabel(name)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { hovered = name }
                else if hovered == name { hovered = nil }
            }
            .background(hovered == name ? Color.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 10))
            .overlay(alignment: .leading) {
                if hovered == name {
                    Text(name)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.paper, in: .rect(cornerRadius: 7))
                        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule) }
                        .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
                        .fixedSize()
                        .offset(x: 54)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onDisappear { if hovered == name { hovered = nil } }
    }
}

private struct SmallClock: View {
    @EnvironmentObject private var store: Store
    var body: some View {
        let timer = store.state.timer
        HStack(spacing: 8) {
            Text(timer.status == "paused" ? "已暂停" : timer.phase.title).foregroundStyle(.secondary)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(timer.display(context.date)).monospacedDigit()
            }
            Button { store.toggle() } label: {
                Image(systemName: timer.active ? "pause.fill" : "play.fill")
                    .foregroundStyle(timer.phase.tint)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }.iconLabel(timer.toggleText)
        }.disabled(!store.connected)
    }
}
struct MenuClock: View {
    @EnvironmentObject var store:Store
    @State private var now = Date()
    private let timer = Timer.publish(every:1,on:.main,in:.common).autoconnect()
    var body:some View {
        let t=store.state.timer
        HStack(spacing:5){
            Image(systemName:store.connected ? (t.status == "paused" ? "pause.circle" : t.phase.icon) : "exclamationmark.circle")
            Text(t.display(now)).monospacedDigit()
        }.onReceive(timer){now = $0}
    }
}
struct MenuPanel: View {
    @EnvironmentObject var store:Store
    @EnvironmentObject var focus:FocusManager
    @Environment(\.openWindow) var openWindow
    var body:some View {
        let t=store.state.timer
        VStack(spacing:14){
            HStack {
                Label(t.phase.title,systemImage:t.phase.icon).font(.headline).foregroundStyle(t.phase.tint)
                Spacer()
                Text(store.connected ? "第 \(store.state.round) / \(store.state.rounds) 轮" : "连接中").foregroundStyle(.secondary)
            }
            TimelineView(.periodic(from:.now,by:1)){ctx in
                Text(t.display(ctx.date)).font(.system(size:48,weight:.medium,design:.rounded)).monospacedDigit()
            }
            if t.phase == .focus, let name=store.state.dialTask {
                Text(name).lineLimit(2)
            }
            MainButton(compact:true)
            if let active=focus.current {
                Button("本轮解除「\(active.name)」限制") {focus.releaseRound()}
            }
            if let problem=store.problem {Text(problem).font(.caption).foregroundStyle(.secondary)}
            Divider()
            HStack {
                Button("打开番茄钟") {openWindow(id:"home"); NSApp.activate()}
                Spacer()
                Button("网页版") {store.web()}.disabled(!store.connected)
            }.buttonStyle(.borderless)
            Divider()
            HStack {
                SettingsLink { Text("设置…") }
                Spacer()
                Button("退出番茄钟") { NSApp.terminate(nil) }
            }.buttonStyle(.borderless)
        }.padding(18).frame(width:270)
    }
}

struct ContentView: View {
    @EnvironmentObject var store:Store
    @EnvironmentObject var focus:FocusManager
    @Binding var tab: Destination
    @State private var showNavigation = true
    @State private var weekly = true
    @StateObject private var taskWorkspace = TaskWorkspace()
    @State private var date = Date()
    @Environment(\.openSettings) private var openSettings
    @AppStorage("assistantPreferencesTab") private var assistantPreferencesTab = false
    @AppStorage("assistantSidebar") private var sidebar = false
    @ViewBuilder private var destination: some View {
        switch tab {
        case .home: HomeView { date = Date(); tab = .calendar }
        case .calendar: CalendarView(date:$date)
        case .report: ReportView(date:$date,weekly:$weekly){ date=$0;tab = .calendar }
        case .focus: EnvironmentView()
        }
    }

    var body:some View {
        HStack(spacing: 0) {
            if showNavigation && !store.immersive {
                NavigationRail(tab: $tab).zIndex(1)
                Divider()
            }
            VStack(spacing:0) {
                if !store.connected {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(store.problem ?? "正在打开本机数据…").font(.callout).textSelection(.enabled)
                        if store.problem != nil {Button("重试"){store.retry()}}
                    }.padding(12).frame(maxWidth:.infinity).background(Color.orange.opacity(0.12))
                }
                if let issue = focus.warning {
                    HStack {Text(issue).font(.callout).lineLimit(3); Spacer();Button("知道了"){focus.warning=nil}}
                        .padding(10).background(Color.orange.opacity(0.1))
                }
                destination
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                 .disabled(!store.connected && tab != .focus)
            }
            .background(Color(nsColor:.windowBackgroundColor))
            .navigationTitle(tab.rawValue)
            .frame(minWidth: 660)
            .overlay(alignment:.bottom){
                if let message=store.message {
                    Text(message).font(.callout).foregroundStyle(.white).multilineTextAlignment(.center)
                        .padding(.horizontal,18).padding(.vertical,10)
                        .background(Color.black.opacity(0.83),in:Capsule()).padding(.bottom,12).allowsHitTesting(false)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(showNavigation && !store.immersive ? "隐藏边栏" : "显示边栏", systemImage: "sidebar.left") {
                    if store.immersive {
                        store.immersive = false
                        showNavigation = true
                    } else {
                        showNavigation.toggle()
                    }
                }
            }
            ToolbarItem(placement: .principal) {
                TimelineView(.everyMinute) { context in
                    HStack(spacing: 5) {
                        Image(systemName: "clock").accessibilityHidden(true)
                        Text(context.date.clock).monospacedDigit()
                    }
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("当前时间 " + context.date.clock)
                }
            }
            if tab != .home {
                ToolbarItem(placement: .automatic) { SmallClock() }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button("在浏览器中打开", systemImage: "globe") { store.web() }.help("在浏览器中打开   ⇧⌘B").disabled(!store.connected)
                Button(store.state.settings.sound ? "关闭到点提示音" : "开启到点提示音",
                       systemImage: store.state.settings.sound ? "speaker.wave.2" : "speaker.slash") {
                    store.send("settings", ["settings":["sound":!store.state.settings.sound]])
                }.help(store.state.settings.sound ? "关闭到点提示音" : "开启到点提示音")
                if sidebar && !store.immersive {
                    Button("显示或收起 AI 助手", systemImage: "sidebar.right") {
                        store.assistant.open.toggle()
                    }.help("显示或收起 AI 助手   ⌘J")
                }
            }
        }
        .environmentObject(taskWorkspace)
        .modifier(AssistantPresentation(chat: store.assistant))
        .tint(.tomato)
        .onReceive(NotificationCenter.default.publisher(for: .openSettings)) { _ in
            assistantPreferencesTab = true
            openSettings()
        }
        .onChange(of:tab, initial:true) { _, destination in
            store.assistant.currentView = destination.rawValue
            store.assistant.referenceDate = destination == .calendar || destination == .report ? date : nil
            store.immersive = false
        }
        .onChange(of:date) { _, day in
            if tab == .calendar || tab == .report { store.assistant.referenceDate = day }
        }
        .onExitCommand{
            if store.assistant.open {store.assistant.open=false}
            else {store.immersive=false}
        }
    }
}
