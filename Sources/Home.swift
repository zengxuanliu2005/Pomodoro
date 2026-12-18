import SwiftUI

struct HomeView: View {
    @EnvironmentObject var store:Store
    @EnvironmentObject var focus:FocusManager
    @State private var confirm: TimerAction?
    @State private var manage = false
    var calendar: () -> Void
    struct TimerAction:Identifiable {
        let id:String
        let value:[String:Any]
        let label:String
        let revision:Int
    }
    var body:some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 830
            let available = min(geo.size.width - (narrow ? 32:60),1080)
            let width = store.immersive ? min(500,available) : available * 0.46
            let diameter = min(width - 18, min(386,max(235,geo.size.height-275)))
            let h = min(geo.size.height - 48, 680)
            HStack(spacing:narrow ? 16:28) {
                VStack(spacing:0) {
                    phasePicker
                    Spacer(minLength:8)
                    Dial().frame(width:diameter,height:diameter)
                    Spacer(minLength:10)
                    controls(compact: width < 300)
                    modePicker
                    sceneSelector
                }.frame(width: width, height: min(h, diameter + 268))
                if !store.immersive {
                    VStack(spacing:18) {
                        DailyHeader(calendar:calendar)
                        Divider()
                        TaskList()
                    }.panel(padding:narrow ? 17:24).frame(maxWidth:.infinity).frame(height:h)
                }
            }
            .frame(width:available)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
        }
        .alert(item:$confirm){entry in
            Alert(title:Text(entry.label+"？"),message:Text("当前阶段的进度将清零，已完成的番茄会保留。"),
                  primaryButton:.destructive(Text(entry.label)){store.send(entry.id,entry.value,revision:entry.revision)},
                  secondaryButton:.cancel(Text("取消")))
        }
        .sheet(isPresented:$manage){ScenePreview()}
    }
    func change(_ type:String,_ title:String,_ args:[String:Any]=[:]){
        if store.state.timer.status == "idle" { store.send(type,args) }
        else { confirm=TimerAction(id:type,value:args,label:title,revision:store.state.revision) }
    }
    var phasePicker:some View {
        HStack(spacing:4){
            ForEach(Phase.allCases,id:\.self){ p in
                let picked = p == store.state.timer.phase
                Button{
                    if !picked {change("phase","切换到"+p.title,["phase":p.rawValue])}
                }label:{
                    HStack(spacing:7){ Image(systemName:p.icon); Text(p.title) }
                        .font(.system(size:14,weight:.medium)).frame(maxWidth:.infinity).frame(height:36)
                        .background(picked ? p.tint : Color.clear,in:Capsule())
                        .foregroundStyle(picked ? Color.white : .secondary)
                }.buttonStyle(.plain).accessibilityAddTraits(picked ? .isSelected:[])
            }
        }.padding(4).frame(maxWidth:325).background(Color.primary.opacity(0.055),in:Capsule())
    }
    private func controls(compact: Bool) -> some View {
        HStack(spacing:compact ? 12 : 16){
            RoundControl(symbol:"arrow.counterclockwise",title:"重置"){change("reset","重置计时")}
            MainButton(compact: compact).keyboardShortcut(.space,modifiers:[])
            RoundControl(symbol:"forward.end",title:"跳过"){change("skip","跳过当前阶段")}
        }
    }
    var modePicker:some View {
        Menu {
            ForEach(Flow.allCases,id:\.self){mode in
                Button{store.send("settings",["settings":["mode":mode.rawValue]])}label:{
                    if mode == store.state.settings.mode { Label(mode.label,systemImage:"checkmark") }
                    else { Text(mode.label) }
                }
            }
        } label:{
            HStack(spacing:7){Image(systemName:"repeat");Text(store.state.settings.mode.label);Image(systemName:"chevron.down").font(.caption)}
                .foregroundStyle(.secondary)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).tint(.secondary).fixedSize().padding(.top,16)
          .help(store.state.settings.mode.explanation)
    }
    var sceneSelector:some View {
        let scene = focus.current ?? focus.resolved(id:store.state.selectedId,items:store.state.tasks)
        return Button {manage=true} label:{
            HStack(spacing:5){
                Image(systemName:"moon.stars")
                Text(scene?.name ?? "选择场景").lineLimit(1)
                Image(systemName:"chevron.right").font(.system(size:9))
            }.font(.callout).foregroundStyle(.secondary).frame(height:24)
        }.buttonStyle(.plain).padding(.top,3).help("选择专注场景")
    }
}

struct Dial: View {
    @EnvironmentObject var store:Store
    var body:some View {
        let t = store.state.timer
        let s = store.state
        GeometryReader { geo in
            let d = min(geo.size.width,geo.size.height)
            let label = s.dialTask
            ZStack{
                Circle().fill(.background).overlay(Circle().stroke(Color.rule))
                    .shadow(color:.black.opacity(0.09),radius:12,y:7)
                Circle().stroke(Color.primary.opacity(0.07),lineWidth:d*0.029).padding(d*0.047)
                TimelineView(.periodic(from:.now,by:0.5)){ctx in
                    let value=t.display(ctx.date)
                    ZStack {
                        Circle().trim(from:0,to:min(1,max(0,t.left(ctx.date)/t.duration)))
                            .stroke(t.phase.tint,style:StrokeStyle(lineWidth:d*0.029,lineCap:.round))
                            .rotationEffect(.degrees(-90)).padding(d*0.047)
                        Text(value)
                            .font(.system(size:d*(value.count>5 ? 0.187:0.221),weight:.semibold,design:.rounded))
                            .monospacedDigit().offset(y:-d*0.036).accessibilityLabel("剩余时间 "+value)
                    }
                }
                Canvas{context,size in
                    let r=size.width/2
                    for i in 0..<60 {
                        let major=i%5==0
                        let angle=Double(i)*Double.pi/30
                        var mark=Path()
                        mark.move(to:CGPoint(x:r+cos(angle)*r*0.85,y:r+sin(angle)*r*0.85))
                        let length=major ? 0.786:0.82
                        mark.addLine(to:CGPoint(x:r+cos(angle)*r*length,y:r+sin(angle)*r*length))
                        context.stroke(mark,with:.color(.primary.opacity(major ? 0.48:0.21)),style:StrokeStyle(lineWidth:major ? 2:1.1,lineCap:.round))
                    }
                }
                if let label, t.phase == .focus {
                    Text(label).lineLimit(1).font(.system(size:d*0.042,weight:.medium)).frame(maxWidth:d*0.56)
                        .foregroundStyle(.secondary).offset(y:-d*0.232)
                }
                Text(t.phase == .focus ? "第 \(s.round) / \(s.rounds) 轮" : t.phase.title+"时间")
                    .font(.system(size:d*0.046,weight:.medium)).foregroundStyle(.secondary).offset(y:d*0.145)
                let dot = min(8.4,d*0.56/Double(s.rounds)/1.9)
                HStack(spacing:dot*0.9){
                    ForEach(0..<s.rounds,id:\.self){i in
                        Circle().fill(i<s.round ? t.phase.tint:.secondary.opacity(0.2))
                            .frame(width:dot,height:dot)
                            .background{
                                if i==s.round-1 && t.phase == .focus {Circle().fill(t.phase.tint.opacity(0.17)).padding(-2.5)}
                            }
                    }
                }.offset(y:d*0.231)
            }
        }
    }
}
struct DailyHeader:View {
    @EnvironmentObject var store:Store
    var calendar:()->Void
    var body:some View{
        TimelineView(.periodic(from:.now,by:5)){_ in
            let now=Date()
            let d=store.state.day(now,now:now)
            VStack(spacing:18) {
                HStack {
                    Text("今日概览").font(.title3.bold())
                    Spacer()
                    Button(action:calendar){
                        HStack(spacing:6){
                            Image(systemName:"calendar")
                            Text(now.shortName+" 周"+now.weekday)
                            Image(systemName:"chevron.right").font(.caption2)
                        }.foregroundStyle(.secondary).font(.callout)
                    }.buttonStyle(.plain).help("日历")
                }
                HStack(spacing:8){
                    Metric(symbol:"clock",name:"专注时长",number:d.minutesText,unit:"分钟",tint:.tomato)
                    Divider().frame(height:42)
                    Metric(symbol:"checkmark.circle",name:"完成任务",number:String(d.goals),unit:"项",tint:.leaf)
                        .help("按今天勾选的最末级任务统计，自动完成的上级不重复计数。")
                }
            }
        }
    }
}
struct Metric:View {
    let symbol:String, name:String,number:String,unit:String,tint:Color
    var body:some View {
        VStack(alignment:.leading,spacing:7){
            HStack(spacing:5){
                Image(systemName:symbol).foregroundStyle(tint)
                Text(name).foregroundStyle(.secondary)
            }.font(.system(size:12)).lineLimit(1)
            HStack(alignment:.firstTextBaseline,spacing:4){
                Text(number).monospacedDigit().font(.system(size:25,weight:.semibold))
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }.lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth:.infinity)
    }
}

struct PreferencesWindow: View {
    @EnvironmentObject private var store: Store
    @AppStorage("assistantPreferencesTab") private var assistantTab = false

    var body: some View {
        TabView(selection: $assistantTab) {
            TimerPreferences(initial: store.state)
                .tabItem { Label("计时与通用", systemImage: "timer") }.tag(false)
            KeyPane(chat: store.assistant)
                .tabItem { Label("AI 助手", systemImage: "sparkles") }.tag(true)
        }
        .frame(width: 480, height: 500)
        .onAppear { store.refreshAlerts() }
    }
}

private struct TimerPreferences: View {
    @EnvironmentObject private var store: Store
    @State private var initial: Snapshot
    @State private var draft:Preferences
    @State private var applyNow=false
    @State private var issue:String?
    init(initial: Snapshot) {
        _initial = State(initialValue: initial)
        _draft = State(initialValue: initial.settings)
    }

    private func resetDraft() {
        initial = store.state
        draft = initial.settings
        applyNow = false
        issue = nil
    }

    var body:some View{
        let current = store.state.timer
        let allow = initial.timer.runId == current.runId && current.status != "idle" && draft.minutes(current.phase)*60000 != Int(current.duration)
        VStack(spacing: 0) {
            Form {
                Section("计时与循环"){
                    ForEach(Phase.allCases,id:\.self){ phase in
                        let binding = phase == .focus ? $draft.focus : (phase == .short ? $draft.short:$draft.long)
                        MinutesInput(label:phase.title+"时长",value:binding)
                    }
                    Stepper("每组专注 \(draft.rounds) 轮",value:$draft.rounds,in:1...20)
                    Text("第 \(draft.rounds) 轮专注后直接长休，一组共 \(draft.cycleMinutes) 分钟。").font(.caption).foregroundStyle(.secondary)
                    if let rounds=store.state.cycleRounds, rounds != draft.rounds {
                        Text("当前组仍按 \(rounds) 轮完成。").font(.caption)
                    }
                    if allow {
                        Toggle("用新时长重新开始当前阶段",isOn:$applyNow)
                        Text("默认保留当前进度，从下一段起使用新时长。").font(.caption)
                    }
                    Picker("运行模式",selection:$draft.mode) {ForEach(Flow.allCases,id:\.self){Text($0.label).tag($0)}}
                    Text(draft.mode.explanation).font(.caption).foregroundStyle(.secondary)
                }
                Section("外观与提醒"){
                    Toggle("深色模式",isOn:$draft.dark)
                    Toggle("到点提示音",isOn:$draft.sound)
                    HStack{
                        Text("系统通知");Spacer()
                        Text(store.notificationStatus).foregroundStyle(.secondary).font(.caption)
                        Button("请求授权"){store.enableAlerts()}
                    }

                }
                Section("本机数据"){
                    Text(store.state.backupError == true ? "备份异常，请检查数据目录的备份文件夹。" : "每日备份保留 30 天。最近一次 "+(store.state.backupDate ?? "尚无记录"))
                    HStack{
                        Button("打开数据目录"){NSWorkspace.shared.open(store.config.root)}
                        Button("在浏览器中打开"){store.web()}
                    }
                }
            }.formStyle(.grouped)
            HStack {
                if let issue { Text(issue).foregroundStyle(.red).font(.callout) }
                Spacer()
                Button("还原", action: resetDraft)
                Button("保存") { save(allow) }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(!store.connected)
            }
            .disabled(draft == initial.settings && !(allow && applyNow))
            .padding([.horizontal, .bottom], 18)
        }
        .onChange(of: store.state.settings) { _, _ in
            if draft == initial.settings { resetDraft() }
        }
    }
    func save(_ allow:Bool) {
        var changed = draft.dictionary
        for (k,v) in initial.settings.dictionary where String(describing:changed[k]!) == String(describing:v) {changed.removeValue(forKey:k)}
        guard !changed.isEmpty || (allow && applyNow) else {return}
        var values:[String:Any] = ["settings":changed,"expected":initial.settings.dictionary,"applyNow":allow && applyNow]
        if let run = initial.timer.runId {values["runId"]=run}
        Task {
            if await store.perform("settings",values) {resetDraft()}
            else {issue=store.actionError ?? "暂时无法保存"}
        }
    }
}

struct MinutesInput: View {
    var label:String
    @Binding var value:Int
    var body:some View {
        HStack {
            Text(label)
            Spacer()
            TextField(label,value:$value,format:.number).multilineTextAlignment(.trailing).frame(width:58).labelsHidden()
            Text("分钟").foregroundStyle(.secondary)
            Stepper(label,value:$value,in:1...180).labelsHidden()
        }
    }
}
