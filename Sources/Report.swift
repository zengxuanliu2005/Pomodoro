import SwiftUI

struct Summary {
    struct Bar:Identifiable {
        var id:String {date.dayKey}
        let date:Date
        let focusMs:Double
        let goals:Int
    }
    var focusMs=0.0,goals=0
    var days=[Bar]()
    init(_ state:Snapshot,date:Date,weekly:Bool,now:Date=Date()) {
        for d in date.period(weekly:weekly) {
            let data=state.day(d,now:now)
            focusMs+=data.totalMs
            goals+=data.goals
            days.append(Bar(date:d,focusMs:data.totalMs,goals:data.goals))
        }
    }
}

struct ReportView: View {
    @EnvironmentObject var store:Store
    @Binding var date:Date
    var onSelect:(Date)->Void
    @State private var weekly=true
    @State private var hovering:String?
    var body:some View {
        ScrollView {
            VStack(spacing:18){
                HStack(spacing:18){
                    PeriodChooser(date:$date,weekly:weekly)
                    Picker("周期",selection:$weekly){
                        Text("周报").tag(true)
                        Text("月报").tag(false)
                    }.pickerStyle(.segmented).labelsHidden().frame(width:140)
                }
                TimelineView(.periodic(from:.now,by:5)){_ in
                    let data=Summary(store.state,date:date,weekly:weekly)
                    VStack(spacing:18){
                        HStack {
                            Metric(symbol:"clock",name:"专注时长",number:minuteLabel(data.focusMs),unit:"分钟",tint:.tomato)
                            Divider().frame(height:42)
                            Metric(symbol:"checkmark.circle",name:"完成任务",number:String(data.goals),unit:"项",tint:.leaf)
                        }.padding(.vertical,4)
                        Divider()
                        chart(data,tasks:false)
                        Divider()
                        chart(data,tasks:true)
                    }
                }
            }.panel(padding:24).padding(24).padding(.bottom,30)
        }
        .onChange(of: weekly) { hovering = nil }
        .onChange(of: date) { hovering = nil }
    }

    func chart(_ data:Summary,tasks:Bool)->some View {
        let tint:Color = tasks ? .leaf : .tomato
        let values=data.days.map{tasks ? Double($0.goals):$0.focusMs}
        let highest=max(1,values.max() ?? 0)
        return VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(tasks ? "每日完成任务":"每日专注").font(.headline)
                Text(tasks ? "项":"分钟").foregroundStyle(.secondary)
                Spacer()
                if let bar=data.days.first(where:{$0.id==hovering}) {
                    Text("\(bar.date.shortName)   \(minuteLabel(bar.focusMs)) 分钟 · \(bar.goals) 项")
                } else {
                    Text(tasks ? "按勾选日期统计，父任务不重复计数":"不含休息和暂停时间")
                }
            }.font(.callout).foregroundStyle(.secondary)
            HStack(alignment:.bottom,spacing:weekly ? 8:2) {
                ForEach(data.days){bar in
                    let day=Date.local.component(.day,from:bar.date)
                    let show=weekly || day==1 || day%5==0
                    let active=hovering==bar.id || Date.local.isDateInToday(bar.date)
                    let value=tasks ? Double(bar.goals):bar.focusMs
                    Button{onSelect(bar.date)}label:{
                        VStack(spacing:6){
                            Spacer(minLength:0)
                            if weekly {
                                Text(tasks ? String(bar.goals):minuteLabel(bar.focusMs)).font(.callout.monospacedDigit())
                            }
                            RoundedRectangle(cornerRadius:4)
                                .fill(value>0 ? tint.opacity(0.85):Color.secondary.opacity(0.18))
                                .frame(maxWidth:weekly ? 43:16)
                                .frame(height:max(value>0 ? 4:2,92*CGFloat(value/highest)))
                            Text(show ? (weekly ? "周"+bar.date.weekday:String(day)) : " ")
                                .font(.caption).lineLimit(1).minimumScaleFactor(0.66).foregroundStyle(active ? tint:.secondary)
                        }.frame(maxWidth:.infinity).frame(height:140).padding(.vertical,5)
                            .background(active ? tint.opacity(0.075):Color.clear,in:RoundedRectangle(cornerRadius:8))
                            .contentShape(Rectangle())
                    }.iconLabel("\(bar.date.shortName)  专注 \(minuteLabel(bar.focusMs)) 分钟，完成 \(bar.goals) 项，查看当日详情")
                        .onHover{inside in hovering=inside ? bar.id:nil}
                }
            }
        }
    }
}
