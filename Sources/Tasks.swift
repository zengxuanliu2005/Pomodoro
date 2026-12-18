import SwiftUI

private enum EditKind {
    case batch(parent:String?)
    case edit(Todo)
    case move(Todo)
}
private struct SheetEdit: Identifiable {
    let id=UUID()
    let kind:EditKind
}
struct Choice:Identifiable {
    let id=UUID()
    let title:String
    let text:String
    let button:String
    let destructive:Bool
    let action:()->Void
    var alert:Alert {
        Alert(title:Text(title),message:Text(text),
              primaryButton:destructive ? .destructive(Text(button),action:action):.default(Text(button),action:action),
              secondaryButton:.cancel(Text("取消")))
    }
}
@MainActor final class TaskWorkspace: ObservableObject {
    @Published var scope = ListScope.all
    @Published var drafts: [ListScope: String] = [:]
    var draft: String {
        get { drafts[scope, default: ""] }
        set { drafts[scope] = newValue }
    }
    private var anchors: [ListScope: String] = [:]
    private var positions: [ListScope: Int] = [:]

    func remember(_ id: String?, rows: [TreeRow], in scope: ListScope) {
        guard let id, let index = rows.firstIndex(where: { $0.id == id }) else { return }
        anchors[scope] = id
        positions[scope] = index
    }

    func anchor(in scope: ListScope, rows: [TreeRow]) -> String? {
        guard let id = anchors[scope], !rows.isEmpty else { return nil }
        if rows.contains(where: { $0.id == id }) { return id }
        return rows[min(positions[scope] ?? 0, rows.count - 1)].id
    }
}

struct TaskList:View {
    @EnvironmentObject var store:Store
    @EnvironmentObject var focus:FocusManager
    @EnvironmentObject private var workspace: TaskWorkspace
    @State private var visibleID: String?
    private var scope: ListScope { workspace.scope }
    @State private var dialog:SheetEdit?
    @State private var confirm:Choice?
    @State private var highlight:String?
    @FocusState private var adding:Bool

    var body:some View {
        TimelineView(.everyMinute) { ctx in
            let state = store.state
            let tree = TaskTree(state.tasks,plans:state.day(ctx.date).planned ?? [])
            let rows = tree.rows(scope)
            let roots = rows.filter{$0.depth == 0}
            let archived = scope == .archive
            VStack(spacing:12) {
                HStack(spacing:7) {
                    Text("任务清单").font(.title3.bold())
                    Text("\(roots.filter{$0.task.done}.count) / \(roots.count)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .padding(.horizontal,8).padding(.vertical,4).background(.secondary.opacity(0.08),in:Capsule())
                    Spacer()
                    Picker("任务筛选",selection:$workspace.scope){
                        ForEach(ListScope.allCases,id:\.self){Text($0.rawValue).tag($0)}
                    }.labelsHidden().pickerStyle(.menu).fixedSize()
                    Menu {
                        Button("批量添加任务…"){dialog=SheetEdit(kind:.batch(parent:nil))}
                        Button("撤销上次删除"){store.send("undo")}.disabled(state.canUndo != true)
                        Divider()
                        Button("归档已完成任务…"){
                            confirm=Choice(title:"归档已完成任务？",text:"归档后保留上级进度和番茄数，可从“已归档”恢复。",button:"归档",destructive:false){
                                store.send("archiveDone",revision:state.revision)
                            }
                        }.disabled(!state.tasks.contains{$0.done && !$0.stored})
                    }label:{Image(systemName:"ellipsis").frame(width:20,height:24)}
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("管理任务")
                }
                if !archived {
                    HStack {
                        TextField(scope == .planned ? "添加今日任务…":"添加新任务…",text:$workspace.draft)
                            .textFieldStyle(.plain).focused($adding).onSubmit(add).font(.system(size:14))
                        Button(action:add) {
                            Image(systemName:"plus").font(.system(size:15,weight:.semibold)).frame(width:29,height:29)
                                .foregroundStyle(.white).background(Color.tomato,in:RoundedRectangle(cornerRadius:8))
                        }.iconLabel("添加任务")
                    }.padding(.leading,12).padding(.trailing,6).frame(height:42)
                     .background(Color.secondary.opacity(0.065),in:RoundedRectangle(cornerRadius:11))
                     .overlay(RoundedRectangle(cornerRadius:11).stroke(adding ? Color.tomato.opacity(0.6) : Color.rule))
                }
                if rows.isEmpty {
                    VStack(spacing:10){
                        Image(systemName:archived ? "archivebox":"checklist").font(.system(size:35,weight:.light)).foregroundStyle(.secondary)
                        Text(archived ? "还没有归档" : (scope == .planned ? "今天还没有计划" : "还没有任务")).font(.headline)
                        Text(archived ? "已完成的任务可在菜单中归档" : (scope == .planned ? "添加任务，或从任务菜单加入今天":"添加一个任务，或直接开始专注"))
                            .font(.callout).foregroundStyle(.secondary)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                } else {
                    ScrollViewReader{ proxy in
                        ScrollView {
                            LazyVStack(spacing:4){
                                ForEach(rows){row in
                                    taskRow(row,tree:tree,state:state).id(row.id)
                                }
                            }.scrollTargetLayout()
                        }
                        .scrollPosition(id: $visibleID, anchor: .top)
                        .onChange(of: scope, initial: true) { _, active in
                            visibleID = workspace.anchor(in: active, rows: rows)
                        }
                        .onChange(of: visibleID) { _, id in
                            workspace.remember(id, rows: rows, in: scope)
                        }
                        .onChange(of:highlight){_,id in
                            if let id { withAnimation { proxy.scrollTo(id,anchor:.center) };highlight=nil }
                        }
                    }
                }
            }
        }
        .sheet(item:$dialog){ d in
            TaskSheet(kind:d.kind,initial:store.state,today:scope == .planned){ newID in
                if scope == .archive {workspace.scope = .all}
                highlight=newID
            }
        }
        .alert(item:$confirm){ $0.alert }
    }
    func add(){
        let destination = scope
        let previous = workspace.drafts[destination, default: ""]
        let value=previous.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty else {adding=true;return}
        Task {
            if await store.perform("add",["items":[["name":value]],"today":destination == .planned]){
                if workspace.drafts[destination] == previous { workspace.drafts[destination] = "" }
                guard scope == destination else { return }
                adding=true
                highlight=store.state.tasks.last?.id
            }
        }
    }
    @ViewBuilder func taskRow(_ row: TreeRow,tree:TaskTree,state:Snapshot)->some View {
        let task = row.task
        let selected = state.selectedId == row.id
        let contents = HStack(spacing:8){
            if row.depth>0 {
                Image(systemName:"arrow.turn.down.right").font(.caption2).foregroundStyle(.tertiary)
                    .padding(.leading,CGFloat(min(4,row.depth)-1)*13)
            }
            Button {
                let command = {store.send("done",["id":task.id,"done":!task.done],revision:state.revision)}
                if row.size>1 {
                    confirm=Choice(title:task.done ? "恢复整组？":"完成整组？",text:"「\(task.name)」及下级 \(row.size-1) 项会一起更新。",button:"确认",destructive:false,action:command)
                } else { command() }
            }label:{
                Image(systemName:task.done ? "checkmark.square.fill":(row.finished>0 ? "minus.square":"square"))
                    .font(.system(size:17)).foregroundStyle(task.done || row.finished>0 ? Color.leaf:.secondary)
            }.iconLabel((task.done ? "恢复 " : "完成 ")+tree.label(task.id)).disabled(task.stored)
            VStack(alignment:.leading,spacing:5){
                if row.depth>4 {Text("第 \(row.depth+1) 级").font(.caption2).foregroundStyle(.secondary)}
                Button {
                    let id:Any = selected ? NSNull() : (task.id as Any)
                    store.send("select",["id":id])
                    if state.timer.phase == .focus && state.timer.status != "idle" {store.say("新选择从下一轮开始生效")}
                } label:{
                    HStack(spacing:5){
                        if row.planned && scope == .all {Image(systemName:"calendar").foregroundStyle(Color.tomato).font(.caption)}
                        Text(task.name).font(.system(size:14,weight:row.size>1 || selected ? .semibold:.regular))
                            .lineLimit(3).strikethrough(task.done).multilineTextAlignment(.leading)
                            .foregroundStyle(selected ? Color.tomato:(task.done ? .secondary:.primary))
                    }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(task.done).help(tree.label(task.id))
                if row.size>1 {
                    Button {store.send("fold",["id":row.id])} label:{
                        HStack(spacing:5){
                            if row.hasChildren {Image(systemName:task.collapsed == true ? "chevron.right":"chevron.down")}
                            ProgressView(value:Double(row.finished),total:Double(max(1,row.leaves))).frame(maxWidth:68).tint(.leaf)
                            Text("小目标 \(row.finished)/\(row.leaves)").fixedSize()
                        }.foregroundStyle(.secondary).font(.caption)
                    }.buttonStyle(.plain).disabled(!row.hasChildren)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            if row.total>0 || row.target>0 {
                HStack(spacing:3){
                    Image(systemName:"timer").foregroundStyle(Color.tomato)
                    Text(row.target>0 ? "\(row.total)/\(row.target)" : "\(row.total)").monospacedDigit()
                }.font(.caption).foregroundStyle(.secondary).fixedSize()
            }
            Menu{ taskMenu(row,tree:tree,state:state) }label:{
                Image(systemName:"ellipsis").frame(width:22,height:25)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
             .accessibilityLabel("管理任务 "+tree.label(task.id))
        }.padding(.horizontal,8).padding(.vertical,7).frame(minHeight:43)
         .background(selected ? Color.tomato.opacity(0.085):.clear,in:RoundedRectangle(cornerRadius:10))
         .overlay { RoundedRectangle(cornerRadius:10).stroke(selected ? Color.tomato.opacity(0.24):.clear).allowsHitTesting(false) }
         .contentShape(Rectangle())
         .contextMenu { taskMenu(row,tree:tree,state:state) }
        if scope == .all {
            contents.draggable("pomodoro-task:"+row.id)
                .modifier(TaskDrop(row:row,tree:tree,revision:state.revision))
        } else {contents}
    }

    @ViewBuilder func taskMenu(_ row:TreeRow,tree:TaskTree,state:Snapshot)->some View {
        let task = row.task
        let sib = tree.children[task.parentId ?? ""] ?? []
        let index = sib.firstIndex(of:row.id) ?? 0
        if task.stored {
            Button("恢复到清单"){store.send("restore",["id":row.id])}
        } else {
            Button(row.planned ? "移出今日计划":"加入今日计划") {store.send("plan",["id":row.id,"planned":!row.planned])}
            Button("添加小目标…"){dialog=SheetEdit(kind:.batch(parent:row.id))}
            Button("编辑任务…"){dialog=SheetEdit(kind:.edit(task))}
            Menu("专注环境"){
                Button("继承上级或默认场景"){focus.assign(nil,to:task.id)}
                Button("不使用场景"){focus.assign("",to:task.id)}
                ForEach(focus.preferences.scenes){scene in
                    Button{focus.assign(scene.id,to:task.id)}label:{
                        if focus.preferences.assignments[task.id]==scene.id {Label(scene.name,systemImage:"checkmark")}
                        else {Text(scene.name)}
                    }
                }
            }
            Divider()
            Button("移动到…"){dialog=SheetEdit(kind:.move(task))}
            Button("上移"){store.send("move",["id":row.id,"to":index-1])}.disabled(index==0)
            Button("下移"){store.send("move",["id":row.id,"to":index+1])}.disabled(index+1>=sib.count)
            if task.done {Button("归档"){store.send("archive",["id":row.id])}}
            Divider()
            Button("删除任务…",role:.destructive) {
                confirm = Choice(title:"删除任务？",text:"删除「\(task.name)」及其下级。可从清单菜单撤销。",button:"删除",destructive:true){
                    store.send("delete",["id":row.id],revision:state.revision)
                }
            }
        }
    }
}

struct TaskDrop: ViewModifier {
    @EnvironmentObject var store:Store
    let row:TreeRow,tree:TaskTree,revision:Int
    @State private var height:CGFloat=48
    @State private var hovering=false
    func body(content:Content)->some View {
        content.onGeometryChange(for:CGFloat.self){$0.size.height} action:{height=$0}
            .background(hovering ? Color.accentColor.opacity(0.12):.clear,in:RoundedRectangle(cornerRadius:9))
            .dropDestination(for:String.self){items,location in
                guard let value=items.first,value.hasPrefix("pomodoro-task:") else{return false}
                let id=String(value.dropFirst("pomodoro-task:".count))
                guard id != row.id, tree.tasks[id] != nil else {return false}
                var args:[String:Any]=["id":id]
                if location.y < height*0.28 || location.y > height*0.72 {
                    args["parentId"] = row.task.parentId.map{$0 as Any} ?? NSNull()
                    let sib=tree.children[row.task.parentId ?? ""] ?? []
                    let i=sib.firstIndex(of:row.id) ?? 0
                    if location.y < height*0.28 {args["beforeId"]=row.id}
                    else if i+1<sib.count {args["beforeId"]=sib[i+1]}
                } else {args["parentId"]=row.id}
                store.send("relocate",args,revision:revision)
                return true
            } isTargeted:{hovering=$0}
    }
}

private struct TaskSheet: View {
    @EnvironmentObject var store:Store
    @Environment(\.dismiss) private var dismiss
    var kind:EditKind
    let initial:Snapshot
    let today:Bool
    var after:(String?)->Void
    @State private var text=""
    @State private var target=0
    @State private var parent=""
    @State private var error=""
    var title:String {
        switch kind {case .edit:"编辑任务"; case .move:"移动任务"; case .batch(let p): p == nil ? "批量添加任务":"添加小目标"}
    }
    var body:some View {
        let tree=TaskTree(initial.tasks)
        VStack(alignment:.leading,spacing:16){
            Text(title).font(.title2.bold())
            switch kind {
            case .edit:
                TextField("任务名称",text:$text).textFieldStyle(.roundedBorder)
                Stepper("预计番茄数   \(target)",value:$target,in:0...999)
                Text("填 0 时按下级目标汇总，没有下级时不设目标。").font(.callout).foregroundStyle(.secondary)
            case .move(let t):
                Text(tree.label(t.id)).lineLimit(2)
                Picker("上级任务",selection:$parent){
                    Text("顶层任务").tag("")
                    ForEach(tree.order.filter{tree.tasks[$0]?.stored != true && !tree.path($0).contains(t.id)},id:\.self){id in
                        Text(tree.label(id)).tag(id)
                    }
                }
            case .batch(let id):
                if let id {Text(tree.label(id)).lineLimit(2).foregroundStyle(.secondary)}
                Text("每行一个"+(id == nil ? "任务":"小目标")).font(.callout)
                TextEditor(text:$text).font(.body).padding(6).frame(height:138)
                    .overlay(RoundedRectangle(cornerRadius:8).stroke(Color.rule))
            }
            if !error.isEmpty {Text(error).foregroundStyle(.red)}
            HStack{
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("保存"){ Task {await save()} }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width:420).onAppear{
            if case .edit(let t)=kind {text=t.name;target=t.target}
            if case .move(let t)=kind {parent=t.parentId ?? ""}
        }
    }
    func save() async {
        var ok=false
        var reveal:String?
        switch kind {
        case .batch(let id):
            let rows=text.split(whereSeparator:\.isNewline).map{["name":String($0)]}
            ok=await store.perform("add",["parentId":id.map{$0 as Any} ?? NSNull(),"items":rows,"today":today && id==nil])
            reveal=store.state.tasks.last?.id
        case .move(let t):
            let parentValue:Any=parent.isEmpty ? NSNull():parent as Any
            ok=await store.perform("relocate",["id":t.id,"parentId":parentValue],revision:initial.revision)
            reveal=t.id
        case .edit(let t):
            let expected:[String:Any]=["name":t.name,"target":t.target]
            ok=await store.perform("edit",["id":t.id,"name":text,"target":target,"expected":expected])
            reveal=t.id
        }
        if ok {after(reveal);dismiss()} else {error=store.actionError ?? "暂时无法保存"}
    }
}
