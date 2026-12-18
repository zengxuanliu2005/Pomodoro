import Foundation
import PlanTransport

@MainActor func verifyAssistantSafety(in root: URL) async throws {
    let now = Date.local.startOfDay(for: Date()).timeIntervalSince1970 * 1000 + 9 * 3600000
    let date = Date(ms: now)
    let item = Todo(id: "item", name: "旧名", target: 3, pomos: 1, done: false)
    var state = Snapshot(revision: 0)
    state.tasks = [item]
    let context = try AssistantContext(state, now: date)
    let read = [
        "先列出差异，等我确认", "仅供参考，先别动清单", "看看这两项有什么不同？", "只核对页码，不要改动", "只描述这张图，不修改任务。",
        "只读", "别动我的任务", "禁止执行", "我只想问，能否修改", "不许保存",
        "先对比", "先看目录", "先给建议", "先展示你的计划", "先核对一下",
        "不要改", "先别修改", "不执行", "只做描述", "暂时不更新",
        "等我说可以再操作", "确认后再写入", "如何改名", "怎么调整时长", "还有多少任务",
        "preview only", "read only", "do not edit", "don't change anything", "Can you explain?"
    ]
    let edit = ToolCall("test", "apply_plan", #"{"actions":[{"op":"edit","id":"t1","name":"新名"}]}"#)
    let tools = try JSONSerialization.jsonObject(with: DeepSeek.definitions(readOnly: true)) as! [Fields]
    precondition(tools.count == 1 && (tools[0]["function"] as? Fields)?["name"] as? String == "read_pomodoro")
    for request in read {
        precondition(AssistantIntent(request) == .read, request)
        do {
            _ = try ToolPlan(calls: [edit], context: context, request: request)
            fatalError("只读请求放行写入")
        } catch {}
    }
    let chat = AssistantChat()
    for verb in ["改成","改为","改名","重命名","更新","调整","修改","改到","设置","设为","调为","调到","rename","change","update"] {
        let request = verb + " 旧名 → 新名"
        let plan = try ToolPlan(calls: [edit], context: context, request: request)
        let preview = try chat.proposeIfNeeded(plan, context: context, text: request, state: state)
        precondition(!preview, request)
        var document = Document(state: state)
        let receipt = try document.applyPlan(["day":date.dayKey,"refs":context.aliases,"plan":plan.changes], now: now)
        precondition(receipt.changes.count == 1 && document.state.tasks[0].name == "新名")
    }
    let ambiguous = try ToolPlan(calls: [edit], context: context, request: "目录有变化")
    let shown = try chat.proposeIfNeeded(ambiguous, context: context, text: "目录有变化", state: state)
    precondition(shown && chat.messages.last?.proposed.count == 1)
    chat.addPhoto(try Data(contentsOf: URL(fileURLWithPath: "Resources/Pomodoro.icns")))
    precondition(chat.proposal == nil)
    let workspace = TaskWorkspace()
    for _ in 0..<10 {
        workspace.scope = .planned
        workspace.drafts[.planned] = "今日草稿"
        workspace.scope = .all
        workspace.drafts[.all] = "全部草稿"
        precondition(workspace.drafts[.planned] == "今日草稿")
    }
    for op in ["start", "pause"] {
        let db = try Database(root.appendingPathComponent("timer-"+op))
        let engine = try Engine(db)
        var s = try await engine.open(at: now)
        func payload(_ type: String, _ revision: Int, _ fields: Fields = [:]) throws -> Data {
            var args = fields
            args["type"] = type
            args["revision"] = revision
            return try JSONSerialization.data(withJSONObject: args)
        }
        if op == "pause" {
            s = try await engine.execute(payload("start", s.revision), from: .native, at: now)
        }
        let token = UUID().uuidString
        let apply: Fields = ["day":date.dayKey,"token":token,"refs":[String:String](),"plan":["timer":op]]
        s = try await engine.execute(payload("assistantApply", s.revision, apply), from: .native, at: now+60000)
        s = try await engine.execute(payload("assistantUndo", s.revision, ["token":token]), from: .native, at: now+180000)
        let end = Date(ms: now+180000)
        precondition(s.timer.display(end) == (op == "pause" ? "24:00" : "23:00"))
        precondition(s.day(end,now:end).totalMs == (op == "pause" ? 60000 : 120000))
        let same: Fields = ["day":date.dayKey,"token":UUID().uuidString,"refs":[String:String](),"plan":["settings":["focus":25]]]
        let unchanged = try await engine.execute(payload("assistantApply",s.revision,same),from:.native,at:now+180000)
        precondition(s.revision == unchanged.revision)
        await engine.shutdown()
    }
    print("30 条只读、15 条明确改名、待确认换图、草稿隔离、真实计时撤回与相同设置通过。")
}
