import SwiftUI

private struct EntryEdit:Identifiable {
    let id=UUID()
    let event:EventItem?
    let date:Date
}
private struct NoteEdit:Identifiable {
    let id=UUID()
    let date:Date
    let initial:String
}
struct PeriodChooser:View {
    @Binding var date:Date
    var weekly=false
    var title:String {
        if weekly {
            let dates=date.period(weekly:true)
            return "\(Date.local.component(.year,from:dates[0])) 年 \(dates[0].shortName) – \(dates[6].shortName)"
        }
        return "\(Date.local.component(.year,from:date)) 年 \(Date.local.component(.month,from:date)) 月"
    }
    var body:some View{
        HStack(spacing:9){
            Button {date=date.shifted(weekly ? -7:-1,by:weekly ? .day:.month)}label:{Image(systemName:"chevron.left").frame(width:24,height:26)}.iconLabel(weekly ? "上一周":"上个月")
            Text(title).font(.title3.weight(.semibold)).monospacedDigit().frame(minWidth:114)
            Button {date=date.shifted(weekly ? 7:1,by:weekly ? .day:.month)}label:{Image(systemName:"chevron.right").frame(width:24,height:26)}.iconLabel(weekly ? "下一周":"下个月")
            Spacer()
            Button(weekly ? "本周":"今天"){date=Date()}
        }
    }
}

struct CalendarView:View {
    @EnvironmentObject var store:Store
    @Binding var date:Date
    @State private var entry:EntryEdit?
    @State private var note:NoteEdit?
    @State private var confirm:Choice?

    var body:some View {
        TimelineView(.periodic(from:.now,by:5)){_ in
          GeometryReader { geo in
            let tight=geo.size.width < 860
            HStack(alignment:.top,spacing:0){
                VStack(spacing:13) {
                    PeriodChooser(date:$date)
                    HStack(spacing:4){
                        ForEach(["一","二","三","四","五","六","日"],id:\.self){item in
                            Text(item).font(.callout).foregroundStyle(.secondary).frame(maxWidth:.infinity)
                        }
                    }
                    month(height:geo.size.height-185)
                    HStack(spacing:13){
                        Label("完成",systemImage:"checkmark").foregroundStyle(Color.leaf)
                        Label("事件",systemImage:"diamond.fill").foregroundStyle(.blue)
                        Label("专注",systemImage:"timer").foregroundStyle(Color.tomato)
                        Label("备注",systemImage:"circle.fill").foregroundStyle(.orange)
                        Spacer()
                    }.font(.caption)
                }.padding(tight ? 14:22)
                Divider()
                journal.frame(width:max(255,geo.size.width*0.32))
            }.panel(padding:0).padding(tight ? 16:26)
          }
        }
        .sheet(item:$entry){ EventForm(item:$0) }
        .sheet(item:$note){ NoteForm(item:$0) }
        .alert(item:$confirm){$0.alert}
    }
    func month(height:CGFloat)->some View {
        let days=date.period(weekly:false)
        let offset=(Date.local.component(.weekday,from:days[0])+5)%7
        let n=(days.count+offset+6)/7
        let h=max(58,(height-CGFloat(n-1)*5)/CGFloat(n))
        return LazyVGrid(columns:Array(repeating:GridItem(.flexible(minimum:20),spacing:5),count:7),spacing:5){
            ForEach(0..<(n*7),id:\.self){ i in
                if i<offset || i>=days.count+offset {Color.clear.frame(height:h)}
                else {
                    let d=days[i-offset]
                    CalendarCell(date:d,selected:d.dayKey==date.dayKey,day:store.state.day(d),height:h){date=d}
                }
            }
        }
    }
    var journal:some View {
        let day=store.state.day(date)
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(date.shortName+" 周"+date.weekday).font(.headline)
                Spacer()
                Button{entry=EntryEdit(event:nil,date:date)}label:{Label("记事件",systemImage:"plus")}.buttonStyle(.borderless)
            }
            Text("专注 \(day.minutesText) 分钟   ·   完成 \(day.goals) 项任务").foregroundStyle(.secondary).font(.callout).monospacedDigit()
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    let entries = records(day)
                    if entries.isEmpty {Text(day.totalMs>0 ? "当天没有任务或事件。" : "这一天还没有记录。").foregroundStyle(.secondary).padding(.vertical,16)}
                    ForEach(entries){ item in
                        HStack(alignment:.top,spacing:9) {
                            Image(systemName:item.icon).foregroundStyle(item.tint).frame(width:16,height:20)
                            VStack(alignment:.leading,spacing:4){
                                HStack {
                                    Text(item.time+"  "+item.summary).font(.caption).foregroundStyle(item.tint)
                                    Spacer()
                                    if let event=item.event {
                                        Button{entry=EntryEdit(event:event,date:date)}label:{Image(systemName:"pencil").frame(width:24,height:24).contentShape(Rectangle())}.iconLabel("编辑"+event.title)
                                        Button {delete(event)}label:{Image(systemName:"trash").frame(width:24,height:24).contentShape(Rectangle())}.iconLabel("删除"+event.title)
                                    }
                                }
                                Text(item.title).font(.body.weight(.medium)).fixedSize(horizontal:false,vertical:true)
                                if let detail=item.event?.detail,!detail.isEmpty {
                                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                                }
                            }
                        }
                    }
                    Divider()
                    HStack {
                        Text("当日备注").font(.headline)
                        Spacer()
                        Button("编辑"){note=NoteEdit(date:date,initial:day.note ?? "")}.buttonStyle(.borderless)
                    }
                    Text((day.note ?? "").isEmpty ? "写下今天的进展和后续安排。" : day.note ?? "")
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .foregroundStyle(.secondary).textSelection(.enabled)
                        .fixedSize(horizontal:false,vertical:true)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,3)
            }.id(date.dayKey)
        }.padding(18)
    }
    func delete(_ event:EventItem) {
        let day=date.dayKey
        confirm=Choice(title:"删除事件？",text:event.title,button:"确认删除",destructive:true){
            store.send("deleteEvent",["id":event.id,"date":day,"expected":event.version])
        }
    }
    struct Record:Identifiable {
        var id:String
        let time:String,title:String,icon:String,summary:String,tint:Color
        var event:EventItem?
    }
    func records(_ day:DayInfo)->[Record] {
        var result:[Record]=[]
        for e in day.events ?? [] {
            result.append(Record(id:e.id,time:e.time.isEmpty ? "全天":e.time,title:e.title,icon:"diamond",summary:"事件",tint:.blue,event:e))
        }
        let completed=Set((day.completed ?? []).map(\.id))
        for task in day.planned ?? [] where !completed.contains(task.id ?? "") {
            result.append(Record(id:"plan"+(task.id ?? task.name),time:"",title:task.name,icon:"calendar",summary:"当日计划",tint:.secondary))
        }
        for t in day.finished {
            result.append(Record(id:"done"+t.id,time:Date(timeIntervalSince1970:t.time/1000).clock,title:t.name,icon:"checkmark",summary:"已完成",tint:.leaf))
        }
        return result.sorted{$0.time<$1.time}
    }
}

struct CalendarCell:View {
    let date:Date,selected:Bool,day:DayInfo,height:CGFloat
    var pick:()->Void
    var body:some View{
        let today=Date.local.isDateInToday(date)
        let events=day.events ?? []
        let goals=day.finished
        let work=goals.first
        Button(action:pick){
            VStack(alignment:.leading,spacing:3){
                HStack(spacing:2){
                    Text("\(Date.local.component(.day,from:date))").font(.system(size:13,weight:today ? .bold:.medium)).foregroundStyle(today ? Color.tomato:.primary)
                    if !(day.note ?? "").isEmpty { Circle().fill(.orange).frame(width:4,height:4) }
                    Spacer(minLength:0)
                    if day.totalMs>0 {Text("\(day.minutesText)m").font(.system(size:10)).foregroundStyle(Color.tomato).minimumScaleFactor(0.62).lineLimit(1)}
                }
                if let work {
                    marker("checkmark",work.name.components(separatedBy:" › ").last ?? work.name,goals.count,.leaf)
                }
                if let e=events.first {marker("diamond.fill",e.title,events.count,.blue)}
                if work==nil && events.isEmpty, let plan=day.planned?.first {
                    marker("calendar",plan.name,day.planned?.count ?? 1,.secondary)
                }
                Spacer(minLength:0)
            }.padding(5).frame(maxWidth:.infinity).frame(height:height)
                .background(selected ? Color.tomato.opacity(0.06):Color.clear,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).stroke(selected ? Color.tomato:Color.rule,lineWidth:selected ? 1.6:1))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("\(date.shortName)  \(day.minutesText) 分钟  \(goals.count) 项完成  \(events.count) 件事")
    }
    func marker(_ icon:String,_ label:String,_ n:Int,_ tint:Color)->some View{
        HStack(spacing:2){
            Image(systemName:icon).font(.system(size:8))
            Text(label).lineLimit(1)
            if n>1 { Text("+\(n-1)").font(.system(size:9)) }
        }.font(.system(size:10.5)).foregroundStyle(tint)
         .padding(.horizontal,3).frame(maxWidth:.infinity,alignment:.leading).frame(height:16)
         .background(tint.opacity(0.10),in:RoundedRectangle(cornerRadius:5))
    }
}

private struct EventForm:View {
    @EnvironmentObject var store:Store
    @Environment(\.dismiss) var dismiss
    let item:EntryEdit
    @State private var name=""
    @State private var time=""
    @State private var details=""
    @State private var error=""
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            Text((item.event == nil ? "添加事件  ":"编辑事件  ")+item.date.dayKey).font(.title3.bold())
            TextField("事件标题",text:$name).textFieldStyle(.roundedBorder)
            TextField("时间，如 14:30，留空为全天",text:$time).textFieldStyle(.roundedBorder)
            Text("详情").font(.headline)
            TextEditor(text:$details).padding(6).frame(height:130).overlay(RoundedRectangle(cornerRadius:9).stroke(Color.rule))
            if !error.isEmpty {Text(error).foregroundStyle(.red)}
            HStack {
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("保存事件"){save()}.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:430).onAppear{
            name=item.event?.title ?? "";time=item.event?.time ?? "";details=item.event?.detail ?? ""
        }
    }
    func save(){
        var args:[String:Any]=["date":item.date.dayKey,"title":name,"time":time,"detail":details]
        if let e=item.event {args["id"]=e.id;args["expected"]=e.version}
        Task {
            if await store.perform("event",args){dismiss()}
            else {error=store.actionError ?? "请稍后重试"}
        }
    }
}
private struct NoteForm: View {
    @EnvironmentObject var store:Store
    @Environment(\.dismiss) var dismiss
    let item:NoteEdit
    @State private var text=""
    @State private var error=""
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("当日备注  "+item.date.dayKey).font(.title3.bold())
            TextEditor(text:$text).frame(height:185).padding(6).overlay(RoundedRectangle(cornerRadius:10).stroke(Color.rule))
            if !error.isEmpty {Text(error).foregroundStyle(.red)}
            HStack {
                Text("\(text.count) / 2000").foregroundStyle(.secondary)
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("保存备注"){
                    Task {
                        if await store.perform("note",["date":item.date.dayKey,"note":text,"expected":item.initial]) {dismiss()}
                        else {error=store.actionError ?? "请稍后重试"}
                    }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:430).onAppear{text=item.initial}
    }
}
