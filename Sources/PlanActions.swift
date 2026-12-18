import Foundation

extension Document {
    // Execute only a constrained tool plan against a private copy of the document.
    mutating func applyPlan(_ a:Fields,now:Double)throws->Snapshot.Receipt {
        guard a["day"] as? String==Date(ms:now).dayKey,
              let plan=a["plan"] as? Fields,let refs=a["refs"] as? [String:String],refs.count<=500,
              refs.keys.allSatisfy({$0.range(of:#"^t[1-9]\d*$"#,options:.regularExpression) != nil}),
              let actions=(plan["actions"] ?? []) as? [Fields],actions.count<=100,
              let settings=(plan["settings"] ?? Fields()) as? Fields,
              let timer=(plan["timer"] ?? "none") as? String,["start","pause","none"].contains(timer)
        else {throw LocalFailure("日期或操作范围已经变化，请重新安排。")}
        try require(Set(plan.keys).isSubset(of:["settings","actions","timer","applyNow"]) &&
                    Set(settings.keys).isSubset(of:["focus","short","long","rounds","mode"]) &&
                    (!actions.isEmpty || !settings.isEmpty || timer != "none"))
        let reset=try boolean(plan["applyNow"] ?? false)
        try require(!reset || settings[state.timer.phase.rawValue] != nil,"计时阶段已经变化。")
        if !settings.isEmpty {
            try apply("settings",["settings":settings,"applyNow":reset,"runId":state.timer.runId ?? ""],at:now)
        }
        var aliases=refs,added=[String:String](),changes=[String]()
        func resolve(_ raw:Any?)throws->String {
            guard let key=raw as? String,let id=aliases[key],state.tasks.contains(where:{$0.id==id}) else {
                throw LocalFailure("没有找到任务，请核对名称和归档状态。")
            }
            return id
        }
        var edited: [String: Fields] = [:]
        for item in actions {
            guard let op=item["op"] as? String else {throw LocalFailure("缺少操作类型。")}
            func check(_ fields:Set<String>)throws {
                try require(Set(item.keys).subtracting(["op"]).isSubset(of:fields),"工具返回了未知参数。")
            }
            if op=="event" {
                try check(["date","time","title","detail"])
                try apply("event",item,at:now)
                changes.append("日历 · "+([item["date"],item["time"],item["title"]].compactMap{$0 as? String}).joined(separator:" "))
                continue
            }
            if op=="add" {
                try check(["id","name","parent","target","today"])
                guard let alias=item["id"] as? String,aliases[alias]==nil,
                      alias.range(of:#"^n[1-9]\d*$"#,options:.regularExpression) != nil else {throw LocalFailure("新任务编号重复或无效。")}
                let parent=try nullableID(item["parent"]).map{try resolve($0)}
                let today=try boolean(item["today"] ?? (parent==nil))
                var input:Fields=["items":[item],"today":today]
                input["parentId"]=parent
                try apply("add",input,at:now)
                let task=state.tasks.last!
                aliases[alias]=task.id;added[alias]=task.id
                changes.append((today ? "今日 · ":"新增 · ")+task.name)
                continue
            }
            let id=try resolve(item["id"])
            let tree=TaskTree(state.tasks)
            guard let task=tree.tasks[id] else {throw LocalFailure("任务已变化。")}
            if ["complete","reopen","delete","archive","restore","move"].contains(op) {
                try require(tree.branch(id).isSubset(of:Set(aliases.values)),"操作涉及未授权的子任务，请核对参考范围。")
            }
            switch op {
            case "edit":
                try check(["id","name","target"])
                try require(item["name"] != nil || item["target"] != nil)
                let title=try nameOf(item["name"] ?? task.name)
                let target=try integer(item["target"] ?? task.target,0...999)
                if item["name"] != nil {
                    if let prior = edited[id]?["name"] as? String, prior != title {
                        throw LocalFailure("「\(task.name)」有两个不同的新名称，请确认后重试。")
                    }
                    edited[id, default: [:]]["name"] = title
                }
                if item["target"] != nil {
                    if let prior = edited[id]?["target"] as? Int, prior != target {
                        throw LocalFailure("「\(task.name)」的预计番茄数有冲突，请确认后重试。")
                    }
                    edited[id, default: [:]]["target"] = target
                }
                guard title != task.name || target != task.target else {continue}
                try apply("edit",["id":id,"name":title,"target":target],at:now)
                changes.append("修改 · "+tree.label(id)+(title==task.name ? "":" → "+title)+(target==task.target ? "" : "（预计 \(task.target) → \(target) 个）"))
            case "move":
                try check(["id","parent"])
                try require(item.keys.contains("parent"))
                let parent:Any = item["parent"] is NSNull ? NSNull() as Any : try resolve(item["parent"])
                try apply("relocate",["id":id,"parentId":parent],at:now)
                changes.append("移动 · "+TaskTree(state.tasks).label(id))
            default:
                try check(["id"])
                let labels=["plan":"加入今日","unplan":"移出今日","complete":"完成","reopen":"恢复未完成",
                            "archive":"归档","restore":"取消归档","delete":"删除","select":"选中"]
                guard let label=labels[op] else {throw LocalFailure("无法执行这项计划。")}
                switch op {
                case "plan","unplan":try apply("plan",["id":id,"planned":op=="plan"],at:now)
                case "complete","reopen":try apply("done",["id":id,"done":op=="complete"],at:now)
                default:try apply(op,["id":id],at:now)
                }
                changes.append(label+" · "+tree.label(id))
            }
        }
        if timer != "none" {
            try apply(timer,at:now)
            changes.append(timer=="start" ? "已启动计时":"已暂停计时")
        }
        return Snapshot.Receipt(added:added,changes:changes)
    }
}
