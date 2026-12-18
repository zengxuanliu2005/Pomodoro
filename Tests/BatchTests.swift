import Foundation
import PlanTransport
import AppKit
import CoreText

private func fixture(_ course: String, pages: [Int]) -> [Todo] {
    var rows = [Todo(id:course,name:course,target:0,pomos:0,done:false)]
    for (index,page) in pages.enumerated() {
        let number = "6.\(index+1)"
        rows.append(Todo(id:course+number,name:"\(number) 例题（第\(page)页）",parentId:course,
                         target:index+1,pomos:1,done:index == 0))
    }
    return rows
}

private func lines(_ pages: [Int], columns: Int = 1, image: Int = 1) -> [DirectoryScan.Line] {
    var lines = [DirectoryScan.Line]()
    for (i,page) in pages.enumerated() {
        let y = Double(i / columns) * 0.008
        let x = Double(i % columns) * 0.5
        let title = CGRect(x:x,y:y,width:0.20,height:0.005)
        let digits = CGRect(x:x+0.32,y:y,width:0.10,height:0.005)
        lines.append(.init(text:"6.\(i+1) 例题",image:image,box:title,confidence:1))
        lines.append(.init(text:"第\(page)页",image:image,box:digits,confidence:1))
    }
    return lines
}

private func rejectPlan(_ work: () throws -> Void) throws {
    do { try work() } catch { return }
    throw LocalFailure("不应接受该提议")
}

@MainActor func verifyBatchEdits(in folder: URL) async throws {
    let old = [2,14,26,45]
    let updated = [3,20,43,69]
    let request = "只按目录更新课程甲第六章四节页码，保留预计番茄数和完成状态"
    try require(ChapterText.chapter(request) == "6","章节数字解析失败")
    var initial = Snapshot(revision:0)
    initial.tasks = fixture("课程甲",pages:old) + fixture("课程乙",pages:old)
    var doc = Document(state:initial)
    let now = Date.milliseconds
    try doc.apply("select",["id":"课程甲6.2"],at:now)
    try doc.apply("start",at:now)
    try doc.apply("select",["id":"课程甲6.3"],at:now)
    initial = doc.state
    let context = try AssistantContext(initial)
    let json = try JSONSerialization.jsonObject(with:Data(context.json.utf8)) as! Fields
    try require(context.aliases[json["currentTask"] as! String] == "课程甲6.2")
    try require(context.aliases[json["selected"] as! String] == "课程甲6.3")
    let query = "按目录更新第六章页码"
    var cases = 0
    var corrections = 0
    for pass in 0..<5 {
        let pages = updated.map { $0 + pass*100 }
        for kind in 0..<6 {
            let length = kind == 1 ? 100 : 4
            let values = length == 4 ? pages : Array(101...200).map { $0 + pass*100 }
            var sample = Snapshot()
            sample.tasks = fixture("课程甲",pages:length == 4 ? old : Array(1...100))
            if kind == 4 { sample.tasks += fixture("课程乙",pages:old) }
            var source = lines(values,columns:kind == 2 ? 2 : 1)
            if kind == 3 { source += lines(values,image:2) }
            if kind == 5 { source.removeLast() }
            var review = DirectoryReview(scan: DirectoryScan(lines:source),context:try AssistantContext(sample),request:query)
            if kind == 4 || kind == 5 {
                let uncertain = try review.resolve()
                try require(uncertain.batch == nil && !uncertain.issues.isEmpty)
                try require(review.revise(kind == 4 ? "课程甲" : "6.4 第\(pages[3])页"))
                corrections += 1
            }
            let result = try review.resolve()
            guard let batch = result.batch else { throw LocalFailure("用例 \(kind) 无可用提议 \(result.issues)") }
            let receipt = try batch.apply(to:&sample)
            try require(receipt.changes.count == length)
            let expected = fixture("课程甲",pages:values)
            try require(sample.tasks.prefix(length+1).map(\.name) == expected.map(\.name))
            let repeated = try DirectoryReview(scan:review.scan,context:AssistantContext(sample),request:request).resolve()
            try require(repeated.batch == nil)
            cases += 1
        }
    }
    try require(cases == 30 && corrections == 10)
    var review = DirectoryReview(scan:DirectoryScan(lines:lines(updated)),context:context,request:request)
    let full = try review.resolve()
    guard let batch = full.batch else { throw LocalFailure("四节未完整匹配") }
    try require(review.revise("6.3先别动"))
    let three = try review.resolve()
    try require(three.batch?.rows.count == 3)
    let conflict = DirectoryScan(lines:lines(updated)+lines([4,20,43,69],image:2))
    var disputed = DirectoryReview(scan:conflict,context:context,request:request)
    let unresolved = try disputed.resolve()
    try require(unresolved.batch == nil)
    try require(disputed.revise("先改能确定的"))
    let partial = try disputed.resolve()
    try require(partial.batch?.rows.count == 3)
    func alias(_ id: String) -> String { context.aliases.first { $0.value == id }!.key }
    try verifyEditInstructions(context)
    try verifyHierarchyQueries()
    let a = alias("课程甲6.1")
    let targetChange = try EditBatch(actions:[["op":"edit","id":a,"target":8]],context:context,request:"更新课程甲的预计番茄数")
    var targetState = initial
    _ = try targetChange.apply(to:&targetState)
    try require(targetState.tasks[1].target == 8 && targetState.tasks[1].name == initial.tasks[1].name)
    let titleChange = try EditBatch(actions:[["op":"edit","id":a,"name":"6.1 习题"]],context:context,request:"课程甲第六章改名")
    _ = try titleChange.apply(to:&targetState)
    try require(targetState.tasks[1].target == 8 && targetState.tasks[1].name == "6.1 习题")
    try rejectPlan { _ = try batch.apply(to:&targetState) }
    for mode in ["move","archive","delete"] {
        var changed = initial
        if mode == "move" { changed.tasks[4].parentId = "课程乙" }
        if mode == "archive" { changed.tasks[4].archived = true }
        if mode == "delete" { changed.tasks.remove(at:4) }
        let before = changed.tasks.map(\.name)
        try rejectPlan { _ = try batch.apply(to:&changed) }
        try require(changed.tasks.map(\.name) == before)
    }
    let b = alias("课程乙6.1")
    for bad in [
        [["op":"edit","id":b,"page":3]],
        [["op":"edit","id":a,"page":3,"target":0]],
        [["op":"edit","id":a,"name":"6.1 错课（第3页）"]],
        [["op":"edit","id":a,"page":3],["op":"edit","id":a,"page":4]],
        Array(repeating:["op":"edit","id":a,"page":3],count:101)
    ] as [[Fields]] {
        try rejectPlan { _ = try EditBatch(actions:bad,context:context,request:request) }
    }
    var large = Snapshot()
    large.tasks = (1...5000).map { Todo(id:"item\($0)",name:"第\($0)节",target:1,pomos:0,done:false) }
    large.selectedId = "item5000"
    var lookup = try AssistantContext(large)
    try require(lookup.aliases.values.contains("item5000"))
    let first = lookup.aliases
    let extra = try lookup.read(["query":"第501节"])
    try require(extra.contains("第501节") && lookup.aliases.values.contains("item501"))
    try require(first.allSatisfy { lookup.aliases[$0.key] == $0.value })
    let page = try lookup.read(["offset":500])
    try require(page.contains("第501节"))
    let actions: [Fields] = (1...100).map { ["op":"edit","id":"t\($0)","name":"更新 \($0)"] }
    let started = DispatchTime.now().uptimeNanoseconds
    let hundred = try EditBatch(actions:actions,context:lookup,request:"批量改名")
    let hundredLines = try hundred.apply(to:&large)
    try require(hundredLines.changes.count == 100)
    print("5000 项中校验并编辑 100 项（毫秒）",Double(DispatchTime.now().uptimeNanoseconds-started)/1e6)
    let db = try Database(folder.appendingPathComponent("bulk"))
    try db.commit(doc,initial:true)
    let engine = try Engine(db)
    var state = try await engine.open(at:now)
    func payload(_ type:String,_ revision:Int,_ fields:Fields) throws -> Data {
        var data = fields
        data["revision"] = revision
        data["type"] = type
        return try JSONSerialization.data(withJSONObject:data)
    }
    let token = UUID().uuidString
    let fields: Fields = ["token":token,"plan":try batch.fields,"day":context.date]
    let original = try payload("assistantApply",state.revision,fields)
    state = try await engine.execute(payload("edit",state.revision,["id":"课程乙6.2","name":"网页另改"]),from:.web,at:now)
    state = try await engine.execute(original,from:.native,at:now)
    try require(state.assistantReceipt?.changes.count == 4 && state.timer == initial.timer)
    try require(state.tasks.map(\.id) == initial.tasks.map(\.id) && state.tasks.map(\.done) == initial.tasks.map(\.done))
    try require(state.tasks.map(\.pomos) == initial.tasks.map(\.pomos) && state.tasks.map(\.target) == initial.tasks.map(\.target))
    let replay = try await engine.execute(original,from:.native,at:now)
    try require(replay.replayed == true && replay.revision == state.revision)
    state = try await engine.execute(payload("fold",state.revision,["id":"课程甲"]),from:.native,at:now)
    state = try await engine.execute(payload("select",state.revision,["id":"课程乙6.2"]),from:.native,at:now)
    state = try await engine.execute(payload("assistantUndo",state.revision,["token":token]),from:.native,at:now)
    try require(state.tasks.prefix(5).map(\.name) == initial.tasks.prefix(5).map(\.name))
    try require(state.tasks.contains { $0.name == "网页另改" } && state.selectedId == "课程乙6.2" && state.timer == initial.timer)
    var second = fields
    second["token"] = UUID().uuidString
    state = try await engine.execute(payload("assistantApply",state.revision,second),from:.native,at:now)
    state = try await engine.execute(payload("edit",state.revision,["id":"课程甲6.4","name":"网页同项"]),from:.web,at:now)
    let cancel = try payload("assistantUndo",state.revision,["token":second["token"]!])
    do { _ = try await engine.execute(cancel,from:.native,at:now); fatalError("覆盖了网页改动") } catch is LocalFailure {}
    let onDisk = try db.read()!.state
    try require(onDisk.revision == state.revision && onDisk.tasks.map(\.name) == state.tasks.map(\.name))
    let addToken = UUID().uuidString
    var create: Fields = ["token":addToken,"plan":["actions":[["op":"add","id":"n1","name":"新增练习"]]],
                          "day":context.date,"refs":[String:String]()]
    state = try await engine.execute(payload("assistantApply",state.revision,create),from:.native,at:now)
    await engine.shutdown()
    let reopened = try Engine(db)
    let dedup = try await reopened.execute(payload("assistantApply",state.revision,create),from:.native,at:now)
    try require(dedup.replayed == true && dedup.tasks.filter{$0.name == "新增练习"}.count == 1)
    create["plan"] = ["actions":[["op":"add","id":"n1","name":"其他练习"]]]
    do { _ = try await reopened.execute(payload("assistantApply",state.revision,create),from:.native,at:now); fatalError() } catch is LocalFailure {}
    await reopened.shutdown()
    print("30 组目录与 10 组澄清、课程与字段保护、5000 项检索、跨端撤回和重启防重通过。")
}


// Optional integration test. The normal suite uses deterministic observation fixtures.
@MainActor func verifyVision(in folder: URL) async throws {
        for (label,width,height,points,count,step) in [("normal",1000,490,31,4,95),("dense",1000,840,18,20,38),("long",1000,4800,24,100,46)] {
            let ctx=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor.white)
            ctx.fill(CGRect(x:0,y:0,width:width,height:height))
            func draw(_ text:String,_ x:Int,_ y:Int){
                let string=NSAttributedString(string:text,attributes:[.font:NSFont.systemFont(ofSize:CGFloat(points)),.foregroundColor:NSColor.black])
                ctx.textPosition=CGPoint(x:x,y:y)
                CTLineDraw(CTLineCreateWithAttributedString(string),ctx)
            }
            let titles=["电磁势与规范变换","推迟势","远区展开与电偶极辐射","磁偶极与电四极辐射"]
            for row in 0..<count {
                let y=height-60-step*row
                draw("6.\(row+1)  "+titles[row%4],30,y)
                let page = row<4 ? [3,20,43,69][row] : 70+row*3
                draw("第 \(page) 页",790,y)
            }
            let src=ctx.makeImage()!
            let bytes=NSBitmapImageRep(cgImage:src).representation(using:.png,properties:[:])!
            let photo = try AssistantPhoto.prepare(bytes)
            if label == "normal" {
                try await verifyDirectoryChat(folder:folder,bytes:bytes,titles:titles)
            }
            let scan = try await DirectoryScan.recognize([photo])
            let groups = Dictionary(grouping: scan.entries, by: \.section)
            var correct = 0
            for row in 0..<count {
                let page = row<4 ? [3,20,43,69][row] : 70+row*3
                let candidates = groups["6.\(row+1)"] ?? []
                if !candidates.isEmpty && candidates.allSatisfy({ $0.title == titles[row%4] && $0.page == page }) {
                    correct += 1
                }
            }
            print("Vision", label, correct, "/", count, "未确认",scan.unreadable.sorted())
            try require(correct * 100 >= count * 98, "清晰目录识别率未达到 98%")
        }
}

@MainActor private func verifyDirectoryChat(folder: URL, bytes: Data, titles: [String]) async throws {
    let url = folder.appendingPathComponent("directoryChat")
    var original = fixture("物理", pages:[2,14,26,45])
    for index in titles.indices {
        original[index+1].name = original[index+1].name.replacingOccurrences(of:"例题",with:titles[index])
    }
    var document = Document()
    document.state.tasks = original
    try Database(url).commit(document,initial:true)
    let store = Store(config:Configuration(root:url))
    store.start()
    for _ in 0..<300 where !store.connected { try await Task.sleep(for:.milliseconds(10)) }
    try require(store.connected,"测试库打开失败")
    let chat = store.assistant
    func send(_ text: String) async throws {
        chat.draft = text
        chat.submit(store)
        for _ in 0..<1000 where chat.busy { try await Task.sleep(for:.milliseconds(10)) }
        try require(!chat.busy && chat.error == nil,chat.error ?? "本地目录解析超时")
    }
    chat.addPhoto(bytes)
    try await send("第六章先列出差异，等我确认")
    try require(chat.proposal?.plan.edits?.rows.count == 4 && store.state.tasks.map(\.name) == original.map(\.name))
    try await send("先跳过 6.3")
    try require(chat.proposal?.plan.edits?.rows.count == 3)
    try await send("是的")
    try require(store.state.tasks[1].name.contains("第3页") && store.state.tasks[1].done)
    try require(store.state.tasks[3].name.contains("第26页") && store.state.tasks[4].name.contains("第69页"))
    _ = await store.perform("fold",["id":"物理"])
    try await send("撤销")
    try require(store.state.tasks.map(\.name) == original.map(\.name) && store.state.tasks[0].collapsed == true)
    try await send("按刚才图片更新页码")
    try await send("确认")
    try require(store.state.tasks[3].name.contains("第43页"))
    let version = store.state.revision
    chat.addPhoto(bytes)
    try await send("再核对第六章页码")
    try require(chat.proposal == nil && store.state.revision == version)
    await store.stop()
    print("真实图像 → 差异 → 排除 6.3 → 确认 → 折叠 → 撤回 → 追问原图 → 重复核对通过。")
}


private func verifyEditInstructions(_ context: AssistantContext) throws {
    func key(_ suffix: String) -> String {
        context.aliases.first { $0.value == "课程甲" + suffix }!.key
    }
    let pages = "只改课程甲的页码：6.1 第3页，6.2 第20页，不要改其他内容。"
    try require(AssistantIntent(pages) == .write)
    for read in ["不要改其他内容", "不要改页码，也不要修改其他内容。", "先核对章节，不要改其他内容。",
                 "等我确认后才改，其他内容不要动", "不要改任务", "其他都不要修改。"] {
        try require(AssistantIntent(read) == .read, read)
    }
    let pageActions: [Fields] = [["op":"edit","id":key("6.1"),"page":3],["op":"edit","id":key("6.2"),"page":20]]
    func plan(_ actions:[Fields], _ text:String) throws -> ToolPlan {
        let data = try JSONSerialization.data(withJSONObject:["actions":actions])
        return try ToolPlan(calls:[ToolCall("test","apply_plan",String(decoding:data,as:UTF8.self))],context:context,request:text)
    }
    let edited = try plan(pageActions,pages)
    try require(edited.edits?.rows.count == 2)
    try rejectPlan { _ = try plan([["op":"add","name":"越权","id":"n1"]],pages) }
    try rejectPlan { _ = try plan([["op":"edit","id":key("6.1"),"target":2]],pages) }

    let instruction = "修改课程甲的两个任务。6.2 只调预计数为7，6.3 只改标题为「成像自测」。"
    let count: Fields = ["op":"edit","id":key("6.2"),"target":7]
    let title: Fields = ["op":"edit","id":key("6.3"),"name":"成像自测"]
    for partial in [[count],[title],[count,title]] {
        let edits = try plan(partial,instruction).edits!
        try require(edits.rows.count == 2)
        try require(edits.rows.contains { $0.id == "课程甲6.2" && $0.target == 7 && $0.name == nil })
        try require(edits.rows.contains { $0.id == "课程甲6.3" && $0.target == nil && $0.name == "成像自测" })
    }
    try rejectPlan { _ = try plan([count],instruction.replacingOccurrences(of:"课程甲",with:"")) }
    try rejectPlan { _ = try plan([["op":"edit","id":key("6.2"),"target":5]],instruction) }
    try rejectPlan { _ = try plan([count],"课程甲 6.2 和 6.3 批量修改预计数和标题") }
    func cell(_ text:String,_ x:Double,_ y:Double) -> DirectoryScan.Line {
        .init(text:text,image:1,box:CGRect(x:x,y:y,width:0.2,height:0.05),confidence:1)
    }
    let scan = DirectoryScan(lines:[cell("节号",0,0),cell("新标题",0.35,0),cell("预计数",0.7,0),
                                    cell("6.1",0,0.2),cell("光路练习",0.35,0.2),cell("3",0.7,0.2),
                                    cell("6.2",0,0.4),cell("6.2 反射练习",0.35,0.4)])
    var table = context
    table.titleColumn = scan.titleColumn
    let request = "按图批量改名，把课程甲的标题完整替换成图里的新标题列，只改标题。"
    let actions: [Fields] = [["op":"edit","id":key("6.1"),"name":"6.1 光路练习"],
                             ["op":"edit","id":key("6.2"),"name":"6.2 反射练习"]]
    let batch = try EditBatch(actions:actions,context:table,request:request)
    try require(batch.rows.map(\.name) == ["光路练习","6.2 反射练习"])
    try rejectPlan { _ = try EditBatch(actions:[["op":"edit","id":key("6.2"),"name":"错误"]],context:table,request:request) }
    print("限定范围否定句、混合修改漏项与冲突、表格标题列编号保留和去重通过。")
}


private func verifyHierarchyQueries() throws {
    var state = Snapshot()
    state.tasks = fixture("甲课程",pages:[2,14,26,45]) + fixture("乙课程",pages:[2,14,26,45])
    state.tasks[0].collapsed = true
    state.tasks.append(Todo(id:"other",name:"16.1 例题",target:1,pomos:0,done:false))
    state.tasks.append(Todo(id:"empty",name:"空课程",target:0,pomos:0,done:false))
    state.tasks.append(Todo(id:"old",name:"已归档样本",parentId:"空课程",target:0,pomos:0,done:true,archived:true))
    var context = try AssistantContext(state)
    func rows(_ data: String) throws -> [Fields] {
        try require(!data.contains("已归档样本"))
        let result = try JSONSerialization.jsonObject(with:Data(data.utf8)) as! Fields
        return result["tasks"] as! [Fields]
    }
    let all = try rows(context.json)
    try require(all.first?["childCount"] as? Int == 4)
    for query in ["第六章","第6章","6.1","课程"] {
        let found = try rows(context.read(["query":query]))
        if query == "课程" {
            try require(found.compactMap { $0["childCount"] as? Int } == [4,4,0])
            try require((found[0]["childSample"] as? [String])?.count == 4)
        } else {
            let expected = query == "6.1" ? 2 : 8
            try require(found.count == expected && Set(found.compactMap { $0["parent"] as? String }).count == 2)
        }
    }
    let parent = all[0]["id"] as! String
    let direct = try rows(context.read(["parent":parent]))
    try require(direct.count == 4 && direct.allSatisfy { $0["parent"] as? String == parent })
    let subset = try rows(context.read(["parent":parent,"query":"6.3"]))
    try require(subset.count == 1 && (subset[0]["path"] as? String)?.hasPrefix("甲课程 › ") == true)
    try rejectPlan { _ = try context.read(["parent":"t999"]) }
    let fixed = context.checkedAnswer("这两个课程都没有子任务。",request:"看看第六章的两个课程有什么不同？")
    try require(fixed.contains("甲课程 · 第6章有 4 个") && fixed.contains("乙课程 · 第6章有 4 个") && !fixed.contains("没有子任务"))
    let stray = context.checkedAnswer("两门课均有四节，第一章完成了6.1。",request:"看看第六章的两个课程有什么不同？")
    try require(!stray.contains("第一章") && stray.contains("第6章有 4 个") && stray.contains("（已完成）"))
    let comparison = "甲课程有4个子任务。\n空课程有0个子任务。"
    try require(context.checkedAnswer(comparison,request:"甲课程和空课程各有几个子任务？") == comparison)
    let empty = "空课程没有子任务。"
    try require(context.checkedAnswer(empty,request:"空课程有子任务吗？") == empty)
    let positive = "两个课程都有子任务。"
    try require(context.checkedAnswer(positive,request:"比较这两个课程") == positive)
    state.tasks = fixture("长清单",pages:Array(1...512))
    state.tasks.append(Todo(id:"nested",name:"附录",parentId:state.tasks[1].id,target:1,pomos:0,done:false))
    var paged = try AssistantContext(state)
    let first = try rows(paged.json)
    try require(first.count == 500 && first[0]["childCount"] as? Int == 512 && first[1]["childCount"] as? Int == 1)
    let last = try rows(paged.read(["parent":"t1","offset":500]))
    try require(last.count == 12 && last.last?["id"] as? String == "t513")
    let nested = try rows(paged.read(["parent":"t2"]))
    try require(nested.count == 1 && nested[0]["name"] as? String == "附录")
    print("中文与阿拉伯数字章节匹配、跨课程对照、折叠/已完成/归档、512 项分页和错误否定复核通过。")
}
