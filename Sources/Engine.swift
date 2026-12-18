import Foundation
import CryptoKit

enum InputSource {case native, web}
struct Outdated:LocalizedError {
    let state:Snapshot
    var errorDescription:String? {"内容刚刚更新，请检查后重试。"}
}

extension Snapshot {
    func browserData()throws->Data {
        var copy=self
        copy.assistantReceipt=nil
        copy.replayed=nil
        copy.playAlert=false
        return try JSONEncoder().encode(copy)
    }
}

/// Single serialization point for the clock, both interfaces and AI transactions.
/// No suspension between a revision check, a durable commit and its notification.
actor Engine {
    private let database:Database
    private var doc:Document
    private var undo:(token:String,revision:Int,before:Document)?
    private var editUndo: (token: String, batch: EditBatch)?
    private var closed=false
    nonisolated let updates:AsyncStream<Snapshot>
    private let output:AsyncStream<Snapshot>.Continuation
    init(_ database:Database)throws {
        self.database=database
        if let saved=try database.read(){doc=saved}
        else {
            let empty=Document()
            try database.commit(empty,initial:true)
            doc=empty
        }
        (updates,output)=AsyncStream.makeStream(of:Snapshot.self)
    }
    func shutdown(){closed=true;output.finish()}
    func current(_ now:Double=Date.milliseconds)->Snapshot {
        var s=doc.state
        s.canUndo = !doc.trash.isEmpty
        s.now=now
        (s.backupDate,s.backupError)=database.backupStatus
        return s
    }
    func open(at now:Double=Date.milliseconds)throws->Snapshot {
        database.backupIfDue(now:Date(ms:now))
        try advance(now,connected:false)
        return current(now)
    }
    @discardableResult
    private func commit(_ next:Document,now:Double,ended:Phase?=nil,assistant:(String,Database.AssistantRecord)?=nil)throws->Snapshot {
        var changed=next
        changed.state.revision=doc.state.revision+1
        try database.commit(changed,assistant:assistant)
        doc=changed;undo=nil
        var result=current(now)
        result.ended=ended
        result.playAlert=ended != nil
        output.yield(result)
        return result
    }
    private func advance(_ now:Double,connected:Bool=true)throws {
        try require(!closed,"番茄钟正在退出。")
        var next=doc
        if let phase=next.settle(now,connected:connected) {
            try commit(next,now:now,ended:phase)
        }
    }
    func tick(at now:Double=Date.milliseconds)throws->Snapshot {
        try advance(now)
        let old=database.backupStatus
        database.backupIfDue(now:Date(ms:now))
        let result=current(now)
        if old != database.backupStatus {output.yield(result)}
        return result
    }
    func execute(_ bytes:Data,from origin:InputSource,at now:Double=Date.milliseconds)throws->Snapshot {
        try advance(now)
        guard bytes.count <= (origin == .native ? 1024 : 128)*1024,let a=try? JSONSerialization.jsonObject(with:bytes) as? Fields,
              let type=a["type"] as? String else {throw LocalFailure("操作内容无效或过长。")}
        let revision = try integer(a["revision"], 0...Int.max)
        var next = doc
        if type == "assistantApply" || type == "assistantUndo" {
            guard origin == .native, let token = a["token"] as? String, UUID(uuidString: token) != nil else {
                throw LocalFailure("助手操作仅限原生应用。")
            }
            if type == "assistantUndo" {
                if let last = editUndo, last.token == token {
                    _ = try last.batch.apply(to: &next.state)
                    let result = try commit(next, now: now)
                    editUndo = nil
                    return result
                }
                guard revision == doc.state.revision else { throw Outdated(state: current(now)) }
                guard let last=undo,last.token==token,last.revision==doc.state.revision else {
                    throw LocalFailure("已有新进度或应用已经重启，不能撤销这批操作。")
                }
                let oldTimer = last.before.state.timer
                let currentTimer = doc.state.timer
                if oldTimer.status != currentTimer.status {
                    // A pause/resume reversal takes effect now, never retroactively.
                    try next.apply(currentTimer.active ? "pause" : "start", at: now)
                    return try commit(next, now: now)
                }
                let t=oldTimer
                try require(!t.active || (t.deadline ?? 0)>now,"原计时已到点，不能撤销。")
                return try commit(last.before,now:now)
            }
            let plan = a["plan"] as? Fields ?? [:]
            var payload = a
            payload.removeValue(forKey: "revision")
            let bytes = try JSONSerialization.data(withJSONObject: payload, options: .sortedKeys)
            let digest = Data(SHA256.hash(data: bytes))
            if let saved = try database.assistantRecord(token) {
                try require(saved.digest == digest, "批次编号已用于另一项操作，请重新核对。")
                var result = current(now)
                result.assistantReceipt = saved.receipt
                result.replayed = true
                return result
            }
            // The actor revalidates each bound field against the latest document exactly once.
            let edits = plan["edits"] == nil ? nil : try EditBatch.decode(plan)
            guard revision == doc.state.revision || (edits != nil && revision < doc.state.revision) else {
                throw Outdated(state: current(now))
            }
            let receipt = try next.applyPlan(a, now: now)
            let record = Database.AssistantRecord(digest: digest, receipt: receipt)
            if receipt.changes.isEmpty && next.state.settings == doc.state.settings && next.state.timer == doc.state.timer {
                try database.commit(doc, assistant: (token,record))
                var result = current(now)
                result.assistantReceipt = receipt
                return result
            }
            let inverse = try edits?.reversed(in: next.state)
            let previous = doc
            var result = try commit(next, now: now, assistant: (token,record))
            editUndo = nil
            if let inverse {
                editUndo = (token, inverse)
                result.assistantReceipt = receipt
                return result
            }
            let timerOnly = (plan["actions"] as? [Fields] ?? []).isEmpty &&
                (plan["settings"] as? Fields ?? [:]).isEmpty
            if plan["applyNow"] as? Bool != true &&
                (previous.state.timer.status == next.state.timer.status || timerOnly) {
                undo=(token,result.revision,previous)
            }
            result.assistantReceipt=receipt
            return result
        }
        guard revision == doc.state.revision else { throw Outdated(state: current(now)) }
        try next.apply(type,a,at:now)
        return try commit(next,now:now)
    }
    func webRequest(_ data:Data?) -> (Int,Data) {
        struct Failure:Encodable {let error:String;let state:Snapshot?}
        do {
            let result:Snapshot
            if let data {result=try execute(data,from:.web)}
            else {result=try tick()}
            return (200,try result.browserData())
        } catch {
            let stale=error as? Outdated
            let message=stale?.errorDescription ?? (error as? LocalFailure)?.errorDescription ?? "无法保存此次操作。"
            let failure=Failure(error:message,state:stale?.state)
            return (stale==nil ? 400:409,(try? JSONEncoder().encode(failure)) ?? Data())
        }
    }
}
