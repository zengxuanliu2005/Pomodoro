import Foundation

extension TaskTree {
    func branch(_ id:String)->Set<String> {
        var result=Set<String>(),stack=[id]
        while let current=stack.popLast(),result.insert(current).inserted {
            stack.append(contentsOf:children[current] ?? [])
        }
        return result
    }
}

extension Document {
    private mutating func expand(_ parent:String?,tree:TaskTree) {
        guard let parent else{return}
        let path=Set(tree.path(parent))
        for i in state.tasks.indices where path.contains(state.tasks[i].id) {state.tasks[i].collapsed=false}
    }
    private mutating func plan(_ id:String,_ planned:Bool,_ now:Double)throws {
        let tree=TaskTree(state.tasks)
        guard let item=tree.tasks[id] else {throw LocalFailure("任务已不存在。")}
        let key=Date(ms:now).dayKey
        var list=state.history[key]?.planned ?? []
        if planned {
            try require(!item.stored,"请先恢复已归档任务。")
            if !list.contains(where:{$0.id==id}) {
                list.append(Assignment(id:id,name:tree.label(id)))
                expand(item.parentId,tree:tree)
            }
        } else {list.removeAll{$0.id==id}}
        state.history[key,default:DayInfo()].planned=list
    }

    private mutating func refresh(_ old:TaskTree,_ now:Double)throws {
        let tree=TaskTree(state.tasks),key=Date(ms:now).dayKey
        try require(tree.order.count==state.tasks.count,"上级任务不存在或任务层级成环。")
        for i in state.tasks.indices {
            let id=state.tasks[i].id
            guard let info=tree.info[id] else{continue}
            if info.size>1 {state.tasks[i].done=info.finished==info.leaves}
            let done=state.tasks[i].done
            if !done {state.tasks[i].archived=nil}
            if done && id==state.selectedId {state.selectedId=nil}
            guard let previous=old.tasks[id],previous.done != done else {continue}
            var list=state.history[key]?.completed ?? []
            if done && !list.contains(where:{$0.id==id}) {
                list.append(Completed(id:id,name:tree.label(id),time:now,leaf:info.size==1))
            } else if !done {list.removeAll{$0.id==id}}
            state.history[key,default:DayInfo()].completed=list
        }
    }

    mutating func taskAction(_ type:String,_ a:Fields,_ now:Double)throws {
        let tree=TaskTree(state.tasks)
        let id=try nullableID(a["id"])
        if type=="add" {
            guard let items=a["items"] as? [Fields],(1...100).contains(items.count) else {throw LocalFailure("一次可添加 1 到 100 个任务。")}
            let parent=try nullableID(a["parentId"])
            if let parent {try require(tree.tasks[parent]?.stored==false,"上级不存在或已归档。")}
            let rows=try items.map{ Todo(id:UUID().uuidString,name:try nameOf($0["name"]),parentId:parent,target:try integer($0["target"] ?? 0,0...999),pomos:0,done:false) }
            expand(parent,tree:tree)
            state.tasks+=rows
            if try boolean(a["today"] ?? false) {for row in rows {try plan(row.id,true,now)}}
            try refresh(tree,now)
            return
        }
        if type=="undo" {
            guard let removed=trash.popLast() else {throw LocalFailure("没有可以恢复的删除记录。")}
            for row in removed {state.tasks.insert(row.task,at:min(row.index,state.tasks.count))}
            let restored=TaskTree(state.tasks)
            for row in removed {expand(row.task.parentId,tree:restored)}
            try refresh(tree,now);return
        }
        if type=="archiveDone" || type=="clearDone" {
            for i in state.tasks.indices where state.tasks[i].done {state.tasks[i].archived=true}
            return
        }
        if type=="select" && id==nil && a.keys.contains("id") {state.selectedId=nil;return}
        guard let id,let i=state.tasks.firstIndex(where:{$0.id==id}) else {throw LocalFailure("任务已不存在，请重新选择。")}
        let task=state.tasks[i]
        switch type {
        case "plan":try plan(id,boolean(a["planned"]),now)
        case "select":
            try require(!task.done,"请先恢复已完成的任务。")
            state.selectedId=id
        case "fold":state.tasks[i].collapsed = !(task.collapsed ?? false)
        case "edit":
            let title=try nameOf(a["name"]),target=try integer(a["target"] ?? task.target,0...999)
            let expected=a["expected"] as? Fields
            if let expected {
                guard let name=expected["name"] as? String,let count=expected["target"] as? Int else {throw LocalFailure("旧任务内容不完整。")}
                try require((name==task.name || name==title || title==task.name) &&
                            (count==task.target || count==target || target==task.target),"任务已在另一端更新。")
                if name != title {state.tasks[i].name=title}
                if count != target {state.tasks[i].target=target}
            } else {state.tasks[i].name=title;state.tasks[i].target=target}
        case "done":
            let value=try boolean(a["done"]),ids=tree.branch(id)
            for j in state.tasks.indices where ids.contains(state.tasks[j].id) {state.tasks[j].done=value}
            try refresh(tree,now)
        case "relocate":
            let parent=try nullableID(a["parentId"]),before=try nullableID(a["beforeId"])
            try require(a.keys.contains("parentId"))
            if let parent {
                try require(tree.tasks[parent]?.stored==false,"上级任务不存在或已归档。")
                try require(!tree.branch(id).contains(parent),"不能移动到自己或下级任务。")
            }
            if let before {try require(before != id && tree.tasks[before] != nil && tree.tasks[before]?.parentId==parent,"目标位置已变化。")}
            expand(parent,tree:tree)
            var row=state.tasks.remove(at:i);row.parentId=parent
            let index=state.tasks.firstIndex{$0.id==before} ?? state.tasks.count
            state.tasks.insert(row,at:index)
            try refresh(tree,now)
        case "move":
            let indices=state.tasks.indices.filter{state.tasks[$0].parentId==task.parentId}
            let to=try integer(a["to"],0...(indices.count-1))
            state.tasks.remove(at:i);state.tasks.insert(task,at:indices[to])
        case "delete":
            let ids=tree.branch(id)
            let removed=state.tasks.enumerated().compactMap{ids.contains($0.element.id) ? Removed(index:$0.offset,task:$0.element):nil}
            trash.append(removed)
            if trash.count>10 {trash.removeFirst()}
            if let selected=state.selectedId,ids.contains(selected){state.selectedId=nil}
            state.tasks.removeAll{ids.contains($0.id)}
            try refresh(tree,now)
        case "archive","restore":
            let archive=type=="archive"
            try require(!archive || task.done,"请先完成任务。")
            var ids=tree.branch(id)
            if !archive {ids.formUnion(tree.path(id));expand(task.parentId,tree:tree)}
            for j in state.tasks.indices where ids.contains(state.tasks[j].id) {state.tasks[j].archived=archive ? true:nil}
        default:throw LocalFailure("无法识别的操作。")
        }
    }
}
