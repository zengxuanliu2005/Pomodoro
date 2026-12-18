import SwiftUI
import AppKit

struct ScenePreview: View {
    @EnvironmentObject var focus:FocusManager
    @EnvironmentObject var store:Store
    @Environment(\.dismiss) private var dismiss
    @State private var selected=""
    var body:some View {
        let timer=store.state.timer
        let id=timer.phase == .focus && timer.status != "idle" ? timer.owner?.id : store.state.selectedId
        let scene=focus.preferences.scenes.first{$0.id==selected}
        VStack(alignment:.leading,spacing:17) {
            Text("本轮专注环境").font(.title2.bold())
            Text(id.flatMap{TaskTree(store.state.tasks).label($0)} ?? "未选择任务，使用默认场景").foregroundStyle(.secondary)
            Picker("场景",selection:$selected) {
                Text("不使用场景").tag("")
                ForEach(focus.preferences.scenes){Text($0.name).tag($0.id)}
            }.pickerStyle(.menu)
            if let scene {
                SceneDescription(scene:scene)
            } else { Text("不限制任何应用，也不联动系统静音。").foregroundStyle(.secondary) }
            Text("在侧栏的“专注环境”中设置名单。选择会保存给当前任务，未选任务时保存为默认场景。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                if focus.current != nil {Button("本轮解除"){focus.releaseRound();dismiss()}}
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button(store.state.timer.isFocus ? "应用到本轮":"确认选择"){
                    if let id {focus.assign(selected,to:id)}
                    else {
                        var value=focus.preferences
                        value.defaultID=selected.isEmpty ? nil:selected
                        focus.save(value)
                    }
                    if store.state.timer.isFocus { focus.applyThisRound(store.state) }
                    dismiss()
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width:450)
         .onAppear{focus.loadApps();selected=(focus.current ?? focus.resolved(id:id,items:store.state.tasks))?.id ?? ""}
    }
}

struct SceneDescription:View {
    @EnvironmentObject var focus:FocusManager
    let scene:FocusScene
    var body:some View {
        let limited=scene.limited.map{ key in focus.apps.first{$0.id==key}?.name ?? key }
        VStack(alignment:.leading,spacing:8){
            Text(limited.isEmpty ? "没有受限应用" : (scene.hide ? "隐藏窗口  ":"仅提醒  ") + limited.joined(separator:"、")).lineLimit(5)
            Text("系统专注模式  "+(scene.systemFocus ? scene.name:"不联动"))
            Text("系统组件与终端始终可用。不会退出应用。").font(.caption).foregroundStyle(.secondary)
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:10))
    }
}

private enum RulePage:String,CaseIterable {
    case limits="应用限制",notify="通知放行",stats="使用统计"
}
private enum SortApps:String,CaseIterable {
    case recent="活跃天数",use="前台时长",switches="切换次数",notification="已列通知"
}
private struct AppRank:Identifiable {
    var id:String {app.id}
    let app:InstalledApp
    let usage:Usage
    let count:Int?
    let score:Int
}

struct EnvironmentView:View {
    @EnvironmentObject var focus:FocusManager
    @State private var page=RulePage.limits
    @State private var sceneID=""
    @State private var query=""
    @State private var sort=SortApps.recent
    @State private var onlyMarked=false
    @State private var editing:FocusScene?
    @State private var choice:Choice?
    @State private var guide=false
    @State private var reportDetails=false
    private var selected:FocusScene? {
        focus.preferences.scenes.first{$0.id==sceneID} ?? focus.preferences.scenes.first
    }
    var body:some View {
        // The split view must size this page from the window, never from the
        // estimated height of all rows when the catalog or tab changes.
        GeometryReader { bounds in
            content
                .frame(width:bounds.size.width,height:bounds.size.height,alignment:.topLeading)
        }
        .onAppear {focus.loadApps();sceneID=focus.preferences.defaultID ?? selected?.id ?? ""}
        .onChange(of:page){_,v in query="";onlyMarked=false; sort=v == .notify ? .notification:.recent}
        .sheet(item:$editing){scene in SceneEditor(original:scene){sceneID=$0}}
        .sheet(isPresented:$guide){FocusGuide(scene:selected)}
        .sheet(isPresented:$reportDetails){ReportDetails()}
        .alert(item:$choice){$0.alert}
    }

    private var content:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:16) {
                Picker("专注环境内容",selection:$page) {
                    ForEach(RulePage.allCases,id:\.self){section in Text(section.rawValue).tag(section)}
                }.labelsHidden().pickerStyle(.segmented).frame(width:310)
                Spacer()
                if let active=focus.current {
                    Text("本轮 · "+active.name).font(.callout).lineLimit(1)
                    Button("本轮解除"){focus.releaseRound()}
                }
            }
            if let scene=selected {
                if page != .stats {scenePicker(scene)}
                VStack(alignment:.leading,spacing:15){
                    introduction(scene)
                    Divider()
                    appList(scene)
                }.panel(padding:20)
            }
        }
        .padding(.horizontal,26).padding(.top,22).padding(.bottom,55)
    }

    private func scenePicker(_ scene:FocusScene)->some View {
        let isDefault=focus.preferences.defaultID==scene.id
        let name=focus.preferences.scenes.first{$0.id==focus.preferences.defaultID}?.name
        return VStack(alignment:.leading,spacing:7) {
            HStack(spacing:10) {
                Text("当前编辑").foregroundStyle(.secondary)
                Picker("当前编辑的场景",selection:$sceneID){
                    ForEach(focus.preferences.scenes){s in Text(s.name).tag(s.id)}
                }.labelsHidden().frame(width:154)
                Menu {
                    Button("新建场景…"){editing=FocusScene(name:"")}
                    Button("重命名或删除…"){editing=scene}
                }label:{Text("管理场景")}.fixedSize()
                Spacer()
                Toggle("设为默认场景",isOn:Binding(get:{isDefault},set:{enabled in
                    var prefs=focus.preferences
                    prefs.defaultID=enabled ? scene.id:nil
                    focus.save(prefs)
                })).toggleStyle(.switch).controlSize(.small)
            }
            let message = name.map{"未指定场景的任务会使用「\($0)」。"} ?? "未设置默认场景。可以从首页为任务单独选择。"
            Text(message+" 修改从下一轮生效。").font(.callout).foregroundStyle(.secondary)
        }.onChange(of:sceneID){_,_ in onlyMarked=false}
    }

    @ViewBuilder private func introduction(_ scene:FocusScene)->some View {
        switch page {
        case .limits:
            HStack {
                VStack(alignment:.leading,spacing:7){
                    Text("专注时，哪些应用容易让你分心？").font(.title3.bold())
                    Text("勾选要限制的应用，其他应用照常使用。").foregroundStyle(.secondary)
                }
                Spacer()
                Picker("打开受限应用时",selection:Binding(get:{scene.hide},set:{v in update(scene){$0.hide=v}})){
                    Text("仅提醒").tag(false)
                    Text("3 秒后隐藏").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:192)
            }
            Text(scene.hide ? "先提醒，3 秒后仍在使用时尝试隐藏窗口。应用继续运行，可临时放行 5 分钟。" :
                     "打开受限应用时会显示提醒。你可以继续专注，或临时放行 5 分钟。")
                .font(.callout).foregroundStyle(.secondary)
        case .notify:
            HStack {
                VStack(alignment:.leading,spacing:7) {
                    Text("哪些通知需要及时收到？").font(.title3.bold())
                    Text("先勾选想收到通知的应用，再按右侧指引把名单同步到系统。")
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                Spacer()
                Button("查看设置步骤"){guide=true}.buttonStyle(.borderedProminent)
            }
            Text(scene.systemFocus ? "快捷指令联动已开启。实际放行名单以系统设置为准。" : "勾选只保存建议名单。系统尚未联动，通知保持原样。")
                .foregroundStyle(.secondary).font(.callout)
        case .stats:
            HStack {
                Text("最近 7 天").font(.title3.bold())
                Spacer()
                Toggle("记录前台使用",isOn:Binding(get:{focus.preferences.track},set:{v in
                    var p=focus.preferences;p.track=v;focus.save(p)
                })).toggleStyle(.switch).controlSize(.small)
                Button(focus.reading ? "正在读取…":"更新通知次数"){reportDetails=true}.disabled(focus.reading)
                Menu {
                    Button("刷新应用列表"){focus.loadApps(force:true)}
                    Button("清除本机统计…",role:.destructive){
                        choice=Choice(title:"清除使用统计？",text:"只清除本应用保存的切换、时长和通知汇总，保留任务、场景与系统记录。",button:"清除",destructive:true){focus.clearStatistics()}
                    }
                }label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("统计选项").accessibilityLabel("统计选项")
            }
            VStack(alignment:.leading,spacing:5){
                Text("活跃天数按系统日期标记估算。前台时长和切换次数从开启记录时累计。横线表示没有记录。")
                if let r=focus.report {
                    let diff=r.total-r.subtotal
                    let note = diff>0 ? "有 \(diff) 次无法归属。" : (diff<0 ? "分项超过总数，请核对。":"")
                    Text("通知快照 \(r.updated.dayKey)  \(r.updated.clock)   已列 \(r.subtotal) / \(r.total) 次。"+note)
                } else {Text("通知次数只从你主动读取的系统报表中取得。")}
            }.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
    private func update(_ scene:FocusScene,_ edit:(inout FocusScene)->Void){
        var p=focus.preferences
        guard let i=p.scenes.firstIndex(where:{$0.id==scene.id}) else{return}
        edit(&p.scenes[i]);focus.save(p)
    }
    private func marked(_ scene:FocusScene,_ id:String)->Bool {
        page == .limits ? scene.restricts(id) : scene.notifications.contains(id)
    }
    private func ranked(_ scene:FocusScene)->[AppRank] {
        var result=[AppRank]()
        for app in focus.apps {
            if page == .limits && InstalledApp.protected(app.id) {continue}
            if onlyMarked && !marked(scene,app.id) {continue}
            if !query.isEmpty && !app.name.localizedCaseInsensitiveContains(query) && !app.id.localizedCaseInsensitiveContains(query) {continue}
            let usage=page == .stats ? focus.recent(app.id):Usage()
            let count=page == .limits ? nil:focus.report?.count(app)
            let score:Int
            switch sort {
            case .recent:score=app.days
            case .use:score=Int(usage.seconds)
            case .switches:score=usage.switches
            case .notification:score=count ?? -1
            }
            result.append(AppRank(app:app,usage:usage,count:count,score:score))
        }
        return result.sorted{a,b in
            if a.score != b.score {return a.score>b.score}
            if a.app.days != b.app.days {return a.app.days>b.app.days}
            return a.app.name.localizedStandardCompare(b.app.name) == .orderedAscending
        }
    }
    private func appList(_ scene:FocusScene)->some View {
        let ranks=ranked(scene)
        let count = page == .limits ? scene.limited.count:scene.notifications.count
        return VStack(spacing:10) {
            HStack(spacing:12) {
                TextField("搜索应用",text:$query).textFieldStyle(.roundedBorder).frame(maxWidth:285)
                Spacer()
                if page == .stats {
                    Picker("排序",selection:$sort){ForEach(SortApps.allCases,id:\.self){Text($0.rawValue).tag($0)}}.fixedSize()
                } else {
                    Toggle("只看已选（\(count)）",isOn:$onlyMarked).toggleStyle(.checkbox)
                    Button {focus.loadApps(force:true)} label:{Image(systemName:"arrow.clockwise")}.help("刷新应用").accessibilityLabel("刷新应用").disabled(focus.scanning)
                }
            }
            HStack(spacing:12){
                Text("应用").frame(maxWidth:.infinity,alignment:.leading)
                if page == .stats {
                    Text("活跃天数").frame(width:72)
                    Text("前台时长").frame(width:80)
                    Text("切换次数").frame(width:72)
                    Text("已列通知").frame(width:72)
                } else {
                    Text(page == .limits ? "近 7 天活跃":"快照通知次数").frame(width:112)
                    Text(page == .limits ? "限制使用":"希望收到").frame(width:78)
                }
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal,12)
            // Reserve the same viewport for loading, empty and populated states.
            // Headers and filters remain outside the scroll area.
            GeometryReader { viewport in
                Group {
                    if focus.scanning && focus.apps.isEmpty {
                        ProgressView("正在读取应用列表…")
                    } else if ranks.isEmpty {
                        Text(onlyMarked ? "还没有勾选应用，取消“只看已选”即可挑选。" : "没有找到匹配的应用。")
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView(.vertical) {
                            LazyVStack(spacing:1) {
                                ForEach(ranks){ r in appRow(r,scene) }
                            }
                        }
                        .id(page)
                    }
                }
                .frame(width:viewport.size.width,height:viewport.size.height)
                .clipped()
            }
        }
    }
    private func appRow(_ r:AppRank,_ scene:FocusScene)->some View {
        let item=r.app
        let active=marked(scene,item.id)
        let notices=r.count.map{String($0)+" 次"} ?? "—"
        let days=item.days>0 ? "\(item.days) 天":"—"
        let value=Binding<Bool>(get:{active},set:{v in
            update(scene){state in
                if page == .limits {state.managed[item.id]=v ? false:nil}
                else if v {state.notifications.insert(item.id)}
                else {state.notifications.remove(item.id)}
            }
        })
        return HStack(spacing:12){
            HStack(spacing:10){
                Image(nsImage:NSWorkspace.shared.icon(forFile:item.url.path)).resizable().frame(width:26,height:26)
                Text(item.name).lineLimit(1).font(.system(size:14)).help(item.id)
                if (focus.passes[item.id] ?? .distantPast)>Date() {Text("临时放行").foregroundStyle(Color.leaf).font(.caption)}
            }.frame(maxWidth:.infinity,alignment:.leading)
            if page == .stats {
                Group {
                    Text(days).frame(width:72)
                    Text(r.usage.seconds>0 ? (r.usage.seconds<60 ? "<1 分":"\(Int(r.usage.seconds/60)) 分"):"—").frame(width:80)
                    Text(r.usage.switches>0 ? "\(r.usage.switches) 次":"—").frame(width:72)
                    Text(notices).frame(width:72)
                }.font(.callout).monospacedDigit()
            } else {
                Text(page == .limits ? days:notices).font(.callout).foregroundStyle(.secondary).frame(width:112)
                Toggle((page == .limits ? "限制使用 ":"希望收到通知 ")+item.name,isOn:value).labelsHidden().toggleStyle(.checkbox).frame(width:78)
            }
        }.padding(.horizontal,12).frame(height:42)
         .background(page != .stats && active ? Color.tomato.opacity(0.055):Color.clear,in:RoundedRectangle(cornerRadius:9))
    }
}

private struct SceneEditor:View {
    @EnvironmentObject var focus:FocusManager
    @Environment(\.dismiss) var dismiss
    let original:FocusScene
    var saved:(String)->Void
    @State private var name=""
    @State private var remove=false
    var body:some View {
        VStack(alignment:.leading,spacing:16){
            Text(original.name.isEmpty ? "新建场景":"编辑场景").font(.title2.bold())
            TextField("名称，如“阅读文献”",text:$name).textFieldStyle(.roundedBorder)
            Text("名称应与系统专注模式一致。改名后需重新确认快捷指令。").font(.caption).foregroundStyle(.secondary)
            HStack {
                if !original.name.isEmpty,focus.preferences.scenes.count>1 {
                    Button("删除",role:.destructive){remove=true}
                }
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("保存"){
                    var p=focus.preferences
                    var changed=original
                    changed.name=name.trimmingCharacters(in:.whitespacesAndNewlines)
                    if original.name != changed.name {changed.systemFocus=false}
                    if let i=p.scenes.firstIndex(where:{$0.id==original.id}){p.scenes[i]=changed}
                    else {p.scenes.append(changed)}
                    focus.save(p);saved(changed.id);dismiss()
                }.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || name.count>30 ||
                           focus.preferences.scenes.contains{$0.id != original.id && $0.name==name.trimmingCharacters(in:.whitespacesAndNewlines)})
                 .keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:400).onAppear{name=original.name}
        .alert("删除场景？",isPresented:$remove){
            Button("删除",role:.destructive){
                var p=focus.preferences
                p.scenes.removeAll{$0.id==original.id}
                p.assignments=p.assignments.filter{$0.value != original.id}
                if p.defaultID==original.id {p.defaultID=nil}
                focus.save(p);saved(p.scenes.first?.id ?? "");dismiss()
            }
            Button("取消",role:.cancel){}
        }message:{Text("关联任务将重新继承场景，正在进行的本轮不变。")}
    }
}
private struct FocusGuide:View {
    @EnvironmentObject var focus:FocusManager
    @Environment(\.dismiss) var dismiss
    let scene:FocusScene?
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            if let scene {
                Text("「"+scene.name+"」通知白名单").font(.title2.bold())
                Text("在 macOS 专注模式里建立同名场景，并在“允许部分 App”里加入以下应用。这里的建议不会直接修改系统名单。")
                ScrollView {
                    Text((["番茄钟"]+scene.notifications.map{ key in focus.apps.first{$0.id==key}?.name ?? key }.sorted()).joined(separator:"、"))
                        .frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                }.frame(maxHeight:72)
                Button("打开系统专注模式"){ScreenReader.openSettings(true)}
                Divider()
                Text("快捷指令联动").font(.headline)
                Text("请先按使用说明创建“番茄钟-查询”、“番茄钟-开始”和“番茄钟-结束”。仅当查询返回 NONE 才会发起开启请求。开始指令须设截止时间，结束指令须确认仍是本场景。")
                Text("若已有其他模式、权限不足或指令缺失，计时仍可继续。").foregroundStyle(.secondary)
                Toggle("我已核对三条指令，启用本场景联动",isOn:Binding(get:{
                    focus.preferences.scenes.first{$0.id==scene.id}?.systemFocus ?? false
                },set:{v in
                    var pref=focus.preferences
                    if let i=pref.scenes.firstIndex(where:{$0.id==scene.id}) {pref.scenes[i].systemFocus=v;focus.save(pref)}
                }))
                Text(focus.systemStatus).font(.callout).foregroundStyle(.secondary)
            }
            HStack{Spacer();Button("完成"){dismiss()}.keyboardShortcut(.defaultAction)}
        }.fixedSize(horizontal:false,vertical:true).padding(24).frame(width:460)
    }
}

private struct ReportDetails: View {
    @EnvironmentObject var focus:FocusManager
    @Environment(\.dismiss) var dismiss
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            Text("更新近七天通知次数").font(.title2.bold())
            Text("先在“屏幕使用时间 → 通知次数”选择今天，关闭搜索筛选。授权“辅助功能”后，点击读取，保持报表打开。仅支持简体中文的当日报表。")
            Text("只提取应用名与次数，不读取通知中心、通知标题或正文。系统未列出的次数不会分配给应用。")
                .font(.callout).foregroundStyle(.secondary)
            HStack{
                Button("打开屏幕使用时间"){ScreenReader.openSettings()}
                Button("打开辅助功能授权页"){
                    if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"){NSWorkspace.shared.open(url)}
                }
            }
            if let status=focus.readStatus {Text(status).font(.callout).fixedSize(horizontal:false,vertical:true)}
            if let report=focus.report{
                let source = report.verifiedSnapshot == true ? "历史核对表" : "系统报表"
                Text("\(source)  \(report.updated.dayKey)  \(report.updated.clock)    总数 \(report.total)，列出 \(report.subtotal) 次。").font(.callout)
                ScrollView {
                    VStack(alignment:.leading,spacing:9) {
                        ForEach(report.days,id:\.key){ day in
                            let listed=day.counts.values.reduce(0,+)
                            Text(day.key+"   已列 \(listed) / \(day.total)").font(.callout.bold())
                            Text(day.counts.keys.sorted().map{$0+" "+String(day.counts[$0] ?? 0)}.joined(separator:"，"))
                                .foregroundStyle(.secondary).font(.caption)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.frame(maxHeight:208)
            }
            HStack{
                Spacer()
                Button("关闭"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("读取报表"){focus.readStatistics()}.buttonStyle(.borderedProminent).disabled(focus.reading)
            }
        }.padding(24).frame(width:470)
    }
}
