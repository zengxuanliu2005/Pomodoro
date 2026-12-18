import AppKit
import SwiftUI
import PlanTransport

@MainActor final class AssistantChat:ObservableObject {
    @Published var open=false
    @Published var draft=""
    @Published var photos=[AssistantPhoto]()
    @Published var messages=[ChatTurn]()
    @Published var busy=false
    @Published var applying=false
    @Published var error:String?
    @Published var isConfigured=false
    @Published var dropTarget=false
    @Published var undo:Undo?
    struct Undo {
        let token: String
        let revision: Int
        let associated: UUID
        let timerAction: String?
        let fieldUndo: Bool
        var label: String { timerAction ?? "撤销本次修改" }
    }
    struct Proposal {
        let id: UUID
        let plan: ToolPlan
        let context: AssistantContext
    }
    @Published private(set) var proposal: Proposal?

    private var recentScan: DirectoryScan?
    private var directoryReview: DirectoryReview?

    func discardProposal() {
        directoryReview = nil
        proposal = nil
    }

    func exclude(_ index: Int, from turn: UUID, store: Store) {
        guard !busy, let pending = proposal, pending.id == turn,
              let batch = pending.plan.edits, batch.rows.indices.contains(index) else { return }
        let omitted = batch.rows[index].id
        guard let old = pending.context.tree.tasks[omitted] else { return }
        do {
            if var review = directoryReview, let section = ChapterText.section(old.name) {
                review.exclusions.insert(section)
                try present(review, state:store.state)
            } else {
                discardProposal()
                let keep = Set(batch.rows.map(\.id)).subtracting([omitted])
                let revised = try ToolPlan(batch:batch.selecting(keep))
                _ = try proposeIfNeeded(revised, context:pending.context, text:"待核对", state:store.state)
            }
        } catch {
            discardProposal()
            self.error = DeepSeek.message(error)
        }
    }

    func confirm(_ store: Store, reply: String = "确认") {
        guard !busy, let pending = proposal else { return }
        discardProposal()
        guard pending.plan.edits != nil || pending.context.revision == store.state.revision, pending.context.date == Date().dayKey else {
            error = "清单或日期已变化，请重新核对。"
            return
        }
        messages.append(ChatTurn(user: true, text: reply))
        busy = true
        applying = true
        progress = "正在保存…"
        error = nil
        work = Task {
            defer { busy = false; applying = false; work = nil }
            do { _ = try await execute(pending.plan, context: pending.context, store: store) }
            catch { self.error = DeepSeek.message(error) }
        }
    }
    var currentView: String?
    var referenceDate: Date?
    private var sessionKey=""
    private var work:Task<Void,Never>?
    @Published var progress=""
    var canSend:Bool {
        !busy && (!draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !photos.isEmpty)
    }
    func resetConversation() {
        guard !busy else {return}
        draft=""; photos=[]; messages=[]
        error=nil;undo=nil;discardProposal();recentScan=nil
    }
    func configure(key:String,remember:Bool)throws {
        let cleaned=key.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !cleaned.isEmpty,cleaned.count<512,cleaned.allSatisfy({ $0.isASCII && !$0.isWhitespace && !$0.isNewline }) else {
            throw LocalFailure("请填写完整的 DeepSeek API Key。")
        }
        #if !PREVIEW && !UNIT_TEST
        if remember {try KeyVault.save(cleaned)}
        #endif
        sessionKey=remember ? "" : cleaned
        isConfigured=true; error=nil
    }
    func refreshKeyStatus() {
        isConfigured = !sessionKey.isEmpty || KeyVault.hasSavedItem()
    }
    func removeKey()throws {
        #if !PREVIEW && !UNIT_TEST
        try KeyVault.delete()
        #endif
        sessionKey="";isConfigured=false
    }
    func addPhoto(_ data:Data) {
        guard !busy else{return}
        guard photos.count<4 else{error="每次最多发送 4 张截图。";return}
        do {
            let photo=try AssistantPhoto.prepare(data)
            guard photos.reduce(0,{$0+$1.jpeg.count})+photo.jpeg.count<=12*1024*1024 else {
                throw LocalFailure("这批截图压缩后超过 12 MB，请分开发送。")
            }
            discardProposal();recentScan=nil;photos.append(photo);error=nil
        } catch {self.error=error.localizedDescription}
    }
    func readPhoto(_ url:URL) {
        guard url.isFileURL else{error="请拖入本地图片文件。";return}
        let permission=url.startAccessingSecurityScopedResource()
        defer{if permission {url.stopAccessingSecurityScopedResource()}}
        do {
            let info=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
            guard info.isRegularFile == true,(info.fileSize ?? .max)<=AssistantPhoto.maxBytes else{throw LocalFailure("请选择不超过 24 MB 的图片文件。")}
            addPhoto(try Data(contentsOf:url,options:.mappedIfSafe))
        }catch{self.error="图片无法读取，请选择不超过 24 MB 的本地图片。"}
    }
    func consumeImage(_ board:NSPasteboard)->Bool {
        if let files=board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],!files.isEmpty {
            for url in files.prefix(4){readPhoto(url)}
            return true
        }
        if let data=board.data(forType:.png) ?? board.data(forType:.tiff) {addPhoto(data);return true}
        return false
    }
    func submit(_ store:Store) {
        guard canSend,store.connected else{return}
        let entered=draft.trimmingCharacters(in:.whitespacesAndNewlines)
        if entered.range(of:#"sk-[A-Za-z0-9_-]{20,}"#,options:.regularExpression) != nil {
            draft="";error="检测到疑似密钥，已清空输入并阻止发送。请在设置的“AI 助手”中填写。";return
        }
        guard entered.count <= 12000 else { error = "每条消息最多 12000 个字符。"; return }
        if photos.isEmpty {
            if !messages.suffix(12).contains(where: { !$0.images.isEmpty }) { recentScan = nil }
            if AssistantIntent.confirms(entered) {
                guard proposal != nil else {
                    error = "没有可确认的修改。请先指定要改的内容。"
                    return
                }
                draft = ""
                confirm(store, reply: entered)
                return
            }
            if ["取消","算了","不要了","放弃"].contains(entered) {
                discardProposal()
                draft = ""
                messages.append(ChatTurn(user:false,text:"已取消待确认的修改。"))
                return
            }
            if var review = directoryReview, review.revise(entered) {
                messages.append(ChatTurn(user:true,text:entered))
                draft = ""
                do { try present(review, state:store.state) }
                catch { discardProposal(); self.error = DeepSeek.message(error) }
                return
            }
            if let pending = proposal, let batch = pending.plan.edits,
               let section = ChapterText.section(entered),
               ChapterText.mentions("排除|先别动|跳过|不改|去掉", in:entered) {
                let ids = Set(batch.rows.filter {
                    ChapterText.section(pending.context.tree.tasks[$0.id]?.name ?? "") != section
                }.map(\.id))
                guard ids.count < batch.rows.count else { error = "清单里没有这一节。"; return }
                discardProposal()
                messages.append(ChatTurn(user:true,text:entered))
                draft = ""
                do {
                    let plan = try ToolPlan(batch:batch.selecting(ids))
                    _ = try proposeIfNeeded(plan,context:pending.context,text:entered,state:store.state)
                } catch { self.error = DeepSeek.message(error) }
                return
            }
        }
        discardProposal()
        if photos.isEmpty && ["撤销","撤销上次修改","撤销本次修改","撤销上一次操作"].contains(draft.trimmingCharacters(in:.whitespacesAndNewlines)) {
            guard let undo,undo.fieldUndo || undo.revision==store.state.revision else {
                error="当前没有可以安全撤销的助手操作。";return
            }
            messages.append(ChatTurn(user:true,text:draft));draft=""
            undoLast(store);return
        }
        let text=entered.isEmpty ? "请先描述这张图片，不修改任务。":entered
        let canUseImage = !photos.isEmpty || recentScan != nil
        if canUseImage && DirectoryReview.relevant(text) &&
            (!photos.isEmpty || ChapterText.mentions("图|目录|页码|起始页|差异",in:text)) {
            reviewDirectory(text,store:store)
            return
        }
        #if PREVIEW
        let requestKey="test-only-preview"
        #else
        let requestKey:String
        do {
            requestKey = sessionKey.isEmpty ? try KeyVault.load() : sessionKey
            isConfigured=true
        } catch {
            refreshKeyStatus()
            self.error=isConfigured ? "未获准读取钥匙串，尚未发送消息。请核对系统授权后重试。" : "请先在设置中保存密钥。"
            if !isConfigured { NotificationCenter.default.post(name: .openSettings, object: nil) }
            return
        }
        #endif
        do {
            let ctx=try AssistantContext(store.state,view:currentView,referenceDate:referenceDate)
            let session=try DeepSeek.conversation(key:requestKey,context:ctx,turns:messages,text:text,photos:photos)
            let attachments=photos
            let original=draft
            busy=true;error=nil;draft="";photos=[];progress="正在理解你的要求…"
            let outgoing=ChatTurn(user:true,text:text,photoCount:attachments.count)
            messages.append(outgoing)
            work=Task {
                defer {self.work=nil;self.busy=false;self.applying=false}
                do {
                    let scan = attachments.isEmpty ? nil : try? await DirectoryScan.recognize(attachments)
                    try Task.checkCancellation()
                    var context = ctx
                    context.titleColumn = (attachments.isEmpty ? recentScan : scan)?.titleColumn ?? [:]
                    try await run(session,context:context,text:text,store:store,requestKey:requestKey)
                    if !attachments.isEmpty { recentScan = scan }
                    retainAttachments(attachments, for: outgoing.id)
                } catch {
                    if messages.last?.id==outgoing.id {messages.removeLast()}
                    draft=original;photos=attachments
                    if error is CancellationError || (error as? URLError)?.code == .cancelled {
                        self.error="已停止。输入内容已保留。"
                    } else {self.error=DeepSeek.message(error)}
                }
            }
        }catch{self.error=DeepSeek.message(error)}
    }
    private func retainAttachments(_ attachments: [AssistantPhoto], for turn: UUID) {
        let recent = messages.suffix(12).startIndex
        for index in messages.indices where !messages[index].images.isEmpty && (index < recent || !attachments.isEmpty) {
            messages[index].images = []
        }
        if !attachments.isEmpty, let index = messages.lastIndex(where: { $0.id == turn }) {
            messages[index].images = attachments.map(\.jpeg)
        }
        if !messages.suffix(12).contains(where: { !$0.images.isEmpty }) { recentScan = nil }
    }

    private func reviewDirectory(_ text: String, store: Store) {
        let attachments = photos
        let original = draft
        let snapshot = store.state
        let outgoing = ChatTurn(user:true,text:text,photoCount:attachments.count)
        messages.append(outgoing)
        busy = true
        draft = ""
        photos = []
        error = nil
        progress = "正在核对目录和页码…"
        work = Task {
            defer { work = nil; busy = false }
            do {
                let scan: DirectoryScan
                if attachments.isEmpty, let latest = recentScan {
                    scan = latest
                } else {
                    scan = try await DirectoryScan.recognize(attachments)
                }
                try Task.checkCancellation()
                let context = try AssistantContext(snapshot)
                try present(DirectoryReview(scan:scan,context:context,request:text),state:store.state)
                recentScan = scan
                retainAttachments(attachments, for: outgoing.id)
            } catch {
                discardProposal()
                if messages.last?.id == outgoing.id { messages.removeLast() }
                draft = original
                photos = attachments
                self.error = error is CancellationError ? "已停止，原图已保留。" :
                    ((error as? LocalFailure)?.localizedDescription ?? "无法识别目录，请裁剪清晰的章节和页码。")
            }
        }
    }

    private func present(_ review: DirectoryReview, state: Snapshot) throws {
        proposal = nil
        directoryReview = review
        error = nil
        let result = try review.resolve()
        guard let batch = result.batch else {
            if result.issues.isEmpty {
                directoryReview = nil
                messages.append(ChatTurn(user:false,text:"已核对，无需更新页码。"))
            } else {
                let issues = result.issues.prefix(8).joined(separator:"\n")
                let hint = result.notes.isEmpty ? "" : "\n可补充节号和页码，或回复“先改能确定的”。"
                messages.append(ChatTurn(user:false,text:issues+hint))
            }
            return
        }
        let plan = try ToolPlan(batch:batch)
        _ = try proposeIfNeeded(plan,context:review.context,text:review.request,state:state)
        if let last = messages.indices.last, messages[last].id == proposal?.id {
            let skipped = result.issues.isEmpty ? "" : "\n跳过：" + result.issues.joined(separator:"、")
            messages[last].text = "待核对 \(batch.rows.count) 项页码。" + skipped
            messages[last].proposed = zip(messages[last].proposed,result.notes).map { line, note in
                line + " · " + note
            }
        }
    }

    func cancel() {
        if !applying {work?.cancel()}
    }
    func run(_ session:DeepSeekSession,context:AssistantContext,text:String,store:Store,requestKey:String) async throws {
        // Permit reads before one atomic mutation. A follow-up summary never
        // has permission to repeat or extend a committed transaction.
        var context = context
        for turn in 0..<8 {
            let answer:ToolAnswer
            #if PREVIEW
            try await Task.sleep(for:.milliseconds(350))
            answer=turn==0 ? ToolAnswer("",calls:[ToolCall("read","read_pomodoro","{}")]) :
                ToolAnswer("",calls:[ToolCall("example","apply_plan",Self.example)])
            #else
            answer=try await session.complete()
            #endif
            try Task.checkCancellation()
            if answer.calls.isEmpty {
                messages.append(ChatTurn(user:false,text:context.checkedAnswer(answer.text, request:text)))
                return
            }
            for read in answer.calls where read.name=="read_pomodoro" {
                guard let fields=try? JSONSerialization.jsonObject(with:Data(read.arguments.utf8)) as? [String:Any] else {
                    throw LocalFailure("读取工具参数异常，没有执行。")
                }
                progress="正在核对计时和任务…"
                let data = try context.read(fields)
                guard !data.contains(requestKey) else { throw LocalFailure("检索结果包含当前密钥，已停止发送。") }
                await session.result(data,for:read)
            }
            let writes=answer.calls.filter{$0.name != "read_pomodoro"}
            if writes.isEmpty {continue}
            let plan=try ToolPlan(calls:writes,context:context,request:text)
            try Task.checkCancellation()
            if try proposeIfNeeded(plan, context: context, text: text, state: store.state) { return }
            applying=true;progress="正在同步任务和计时…"
            let result=try await execute(plan,context:context,store:store)
            applying=false
            guard let result, plan.edits == nil else {return}
            progress="已写入，正在整理回复…"
            #if !PREVIEW
            for call in writes {await session.result(result,for:call)}
            if let final=try? await session.complete(final:true),
               let last=messages.indices.last,!final.text.isEmpty {
                messages[last].text=final.text
            }
            #endif
            return
        }
        throw LocalFailure("助手反复请求读取信息，已停止。没有执行修改。")
    }
    func proposeIfNeeded(_ plan: ToolPlan, context: AssistantContext, text: String, state: Snapshot) throws -> Bool {
        guard plan.edits != nil || state.revision == context.revision else { throw LocalFailure("清单已变化，请重新核对。") }
        let actions = plan.changes["actions"] as? [Fields] ?? []
        let settings = plan.changes["settings"] as? Fields ?? [:]
        let timer = plan.changes["timer"] as? String ?? "none"
        let reset = plan.changes["applyNow"] as? Bool == true
        let risky = actions.contains { !["add","select","plan","unplan"].contains($0["op"] as? String ?? "") }
        let mixed = !actions.isEmpty && (!settings.isEmpty || timer != "none")
        if let edits = plan.edits {
            if edits.rows.count == 1, let row = edits.rows.first,
               let name = row.name, let old = row.oldName, row.target == nil,
               text.contains(name), text.contains(old), AssistantIntent(text) == .write,
               state.tasks.filter({ $0.name == old }).count == 1 {
                return false
            }
        } else if AssistantIntent(text) != .review && !risky && !reset && !mixed && actions.count <= 1 && settings.isEmpty {
            return false
        }
        var copy = Document(state: state)
        let receipt = try copy.applyPlan(["day":context.date,"refs":plan.edits == nil ? context.aliases : [:],"plan":plan.changes], now: Date.milliseconds)
        var lines = receipt.changes
        if copy.state.settings != state.settings {
            let s = copy.state.settings
            lines.append("专注 \(s.focus) 分 · 短休 \(s.short) 分 · 长休 \(s.long) 分 · 每组 \(s.rounds) 轮 · \(s.mode.label)")
        }
        if reset { lines.append("重置当前计时") }
        if lines.isEmpty {
            messages.append(ChatTurn(user: false, text: "内容已一致，无需修改。"))
            return true
        }
        let turn = ChatTurn(user: false, text: "请核对以下修改。", proposed: lines)
        messages.append(turn)
        proposal = Proposal(id: turn.id, plan: plan, context: context)
        return true
    }

    private func execute(_ answer:ToolPlan,context:AssistantContext,store:Store) async throws -> String? {
        let token = answer.token
        let before=store.state
        guard answer.edits != nil || before.revision==context.revision else{
            throw LocalFailure("生成计划期间计时或任务发生了变化。没有覆盖新进度，请重新发送。")
        }
        let args:[String:Any]=["token":token,"day":context.date,"refs":answer.edits == nil ? context.aliases : [:],"plan":answer.changes]
        guard await store.perform("assistantApply",args,revision:context.revision),let after=store.planResult,
              let receipt=after.assistantReceipt else {
            throw LocalFailure(store.actionError ?? "未收到保存结果，请先核对任务清单。")
        }
        if after.replayed == true {
            messages.append(ChatTurn(user:false,text:"这批操作之前已处理，未重复执行。"))
            return nil
        }
        if after.revision == before.revision || (answer.edits != nil && receipt.changes.isEmpty) {
            messages.append(ChatTurn(user:false,text:"核对后，任务已经符合这次提交的修改，无需更新。"))
            return nil
        }
        let created=Set(receipt.added.values)
        var details=[String]()
        let s=after.settings
        if let options=answer.changes["settings"] as? [String:Any], !options.isEmpty {
            details.append("专注 \(s.focus) 分  /  短休 \(s.short) 分  /  长休 \(s.long) 分")
            details.append("每组 \(s.rounds) 轮，\(s.mode.label)")
            if before.timer.status != "idle" && answer.changes["applyNow"] as? Bool != true {
                details.append("当前阶段的剩余时间已保留。")
            }
        }
        let tree=TaskTree(after.tasks)
        if !created.isEmpty {
            let planned=Set(after.day(Date()).planned?.compactMap(\.id) ?? [])
            let roots=created.filter{!created.contains(tree.tasks[$0]?.parentId ?? "")}
            let targets=roots.compactMap{tree.info[$0]?.target}.reduce(0,+)
            let note=targets>0 ? "，预计专注 \(targets*s.focus) 分钟":""
            details.append("新增 \(created.count) 项\(note)")
            for id in tree.order where created.contains(id) {
                guard let row=tree.info[id] else{continue}
                let path=tree.path(id)
                let level=path.dropFirst().prefix(while:created.contains).count
                let pad=String(repeating:"　",count:min(4,level))
                let prefix=level>0 ? "↳ " : (planned.contains(id) ? "今日  ":"")
                let estimate=row.target>0 && row.size==1 ? "  ×\(row.target)" : ""
                details.append(pad+prefix+row.task.name+estimate)
            }
        }
        details.append(contentsOf:receipt.changes.filter{!$0.hasPrefix("新增 · ") && !$0.hasPrefix("今日 · ")})
        let result=ChatTurn(user:false,text:answer.edits == nil ? "已完成，以下为本机实际修改。" : "已更新 \(receipt.changes.count) 项。",details:details)
        messages.append(result)
        let timerOnly = (answer.changes["actions"] as? [Fields] ?? []).isEmpty &&
            (answer.changes["settings"] as? Fields ?? [:]).isEmpty
        let changedStatus = answer.edits == nil && after.timer.status != before.timer.status
        if answer.changes["applyNow"] as? Bool == true || (changedStatus && !timerOnly) {
            undo = nil
            messages[messages.count - 1].details.append("计时已变更。本次操作无法整批撤销。")
        } else {
            let action = changedStatus ? (after.timer.active ? "暂停并保留记录" : "继续计时") : nil
            undo = Undo(token: token, revision: after.revision, associated: result.id, timerAction: action, fieldUndo: answer.edits != nil)
        }
        let response:[String:Any]=["success":true,"changed":details,"operationCount":receipt.changes.count]
        if let data=try? JSONSerialization.data(withJSONObject:response) {return String(decoding:data,as:UTF8.self)}
        return "{\"success\":true}"
    }
    func undoLast(_ store:Store) {
        guard let last=undo,!busy else{return}
        discardProposal()
        busy=true;applying=true;progress="正在撤销…"
        Task {
            defer {busy=false;applying=false}
            if await store.perform("assistantUndo",["token":last.token],revision:last.fieldUndo ? store.state.revision : last.revision) {
                undo=nil
                messages.append(ChatTurn(user:false,text:last.timerAction == nil ? "已撤销刚才的修改。" : "已更新计时，保留实际专注时长。"))
            } else {error=store.actionError ?? "无法撤销这一轮修改。"}
        }
    }
    #if PREVIEW || UNIT_TEST
    nonisolated static let example = """
    {"settings":{"focus":40,"short":10,"long":20},"actions":[{"op":"add","id":"n1","name":"复习第三章","today":true},{"op":"add","id":"n2","parent":"n1","name":"3.1 基础概念","target":1},{"op":"add","id":"n3","parent":"n1","name":"3.2 例题自测","target":2}]}
    """
    #endif
}
