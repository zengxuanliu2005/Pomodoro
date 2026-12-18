import Foundation
import CryptoKit

enum ChapterText {
    static let sectionPattern = #"(?<![\d.])\d{1,3}(?:\.\d{1,3})+(?![\d.])"#
    static let pagePattern = #"第\s*([0-9]{1,6})\s*页"#

    static func sections(_ text: String) -> [String] {
        sectionRegex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    static func section(_ text: String) -> String? {
        guard let range = text.range(of: sectionPattern, options: .regularExpression) else { return nil }
        return String(text[range])
    }

    static func pageDigits(_ name: String) -> Range<String.Index>? {
        let matches = pageRegex.matches(in: name, range: NSRange(name.startIndex..., in: name))
        guard matches.count == 1 else { return nil }
        return Range(matches[0].range(at: 1), in: name)
    }

    static func replacingPage(_ old: String, with page: Int) throws -> String {
        guard let range = pageDigits(old), (1...999999).contains(page) else {
            throw LocalFailure("「\(old)」需要一个明确的页码。")
        }
        return old.replacingCharacters(in: range, with: String(page))
    }

    static func chapter(_ text: String) -> String? {
        guard let r = text.range(of: #"第[零〇一二两三四五六七八九十百\d]+章"#, options: .regularExpression) else { return nil }
        let number = String(text[r].dropFirst().dropLast())
        if let n = Int(number) { return String(n) }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.numberStyle = .spellOut
        return formatter.number(from: number.replacingOccurrences(of: "两", with: "二"))?.stringValue
    }

    static func mentions(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: [.caseInsensitive, .regularExpression]) != nil
    }

    static let sectionRegex = try! NSRegularExpression(pattern: sectionPattern)
    static let pageRegex = try! NSRegularExpression(pattern: pagePattern)
}

struct EditBatch: Codable {
    struct Change: Codable {
        let id: String
        let path: Data
        let oldName: String?
        let name: String?
        let oldTarget: Int?
        let target: Int?
    }

    let rows: [Change]
    let pagesOnly: Bool
    let permitsTarget: Bool
    let permitsTitle: Bool

    private static func ancestry(_ id: String, _ tree: TaskTree) throws -> Data {
        let parents = tree.path(id).dropFirst().compactMap { tree.tasks[$0] }
        try require(!parents.contains(where: \.stored), "上级已归档，请重新核对。")
        let values = parents.map { [$0.id, $0.name] }
        return Data(SHA256.hash(data: try JSONEncoder().encode(values)))
    }

    init(actions: [Fields], context: AssistantContext, request: String) throws {
        try require((1...100).contains(actions.count), "共 \(actions.count) 项，请按每批至多 100 项拆分。")
        let tree = context.tree
        let pages = ChapterText.mentions("页|page", in: request)
        let names = ChapterText.mentions("改名|名称|名字|标题|节名|章节名|重命名|rename", in: request)
        let targets = ChapterText.mentions("预计|预估|目标数|番茄数|个番茄|target|estimate", in: request)
        let preserve = ChapterText.mentions(#"(保留|别动|不改|保持|不动|不调整|不修改).{0,6}(预计|预估|番茄|目标)"#, in: request)
        permitsTarget = targets && !preserve && !ChapterText.mentions(#"只.{0,12}页码"#, in: request)
        permitsTitle = !targets || names || pages
        pagesOnly = pages && (!names || ChapterText.mentions(#"只.{0,12}页码|保留.{0,4}(名称|节名|标题)"#, in: request))
        let roots = tree.children[""] ?? []
        let namedRoots = Set(roots.filter { id in
            guard let title = tree.tasks[id]?.name else { return false }
            return request.contains(title)
        })
        let chapter = ChapterText.chapter(request)
        let requestedSections = Set(ChapterText.sections(request))
        var grouped = [String: Fields]()
        var order = [String]()
        for action in actions {
            guard action["op"] as? String == "edit", let key = action["id"] as? String,
                  let id = context.aliases[key], let task = tree.tasks[id], !task.stored,
                  Set(action.keys).isSubset(of: ["id","op","name","target","page"]),
                  action["name"] != nil || action["target"] != nil || action["page"] != nil else {
                throw LocalFailure("批量修改只能使用已读取的任务、标题、页码和预计番茄数。")
            }
            let path = tree.path(id)
            if !namedRoots.isEmpty && namedRoots.isDisjoint(with: path) {
                throw LocalFailure("「\(tree.label(id))」不在指定课程内，请重新核对。")
            }
            if !requestedSections.isEmpty, let section = ChapterText.section(task.name) {
                try require(requestedSections.contains(section), "「\(task.name)」不在指定的小节内。")
            }
            if let chapter {
                let number = ChapterText.section(task.name)?.components(separatedBy: ".").first
                    ?? path.compactMap { tree.tasks[$0].flatMap { ChapterText.chapter($0.name) } }.first
                try require(number == chapter, "「\(tree.label(id))」不在指定章节内。")
            }
            if grouped[id] == nil { order.append(id) }
            if let value = action["target"] {
                try require(permitsTarget, "没有要求修改预计番茄数，已停止整批操作。")
                let count = try integer(value, 0...999)
                if let other = grouped[id]?["target"] as? Int, other != count {
                    throw LocalFailure("「\(task.name)」的预计数有冲突。")
                }
                grouped[id, default: [:]]["target"] = count
            }
            if action["name"] != nil || action["page"] != nil {
                try require(permitsTitle && !(action["name"] != nil && action["page"] != nil), "标题与页码范围冲突。")
                var name: String
                if let value = action["page"] {
                    try require(pages, "请明确需要调整页码。")
                    name = try ChapterText.replacingPage(task.name, with: integer(value, 1...999999))
                } else {
                    name = try nameOf(action["name"])
                }
                if pagesOnly {
                    guard let range = ChapterText.pageDigits(name), let page = Int(name[range]) else {
                        throw LocalFailure("缺少可核对的页码。")
                    }
                    let rebuilt = try ChapterText.replacingPage(task.name, with: page)
                    try require(rebuilt == name, "只允许更新页码，编号和节名应保持原样。")
                    name = rebuilt
                }
                if let other = grouped[id]?["name"] as? String, other != name {
                    throw LocalFailure("「\(task.name)」有两个新名称或页码。")
                }
                grouped[id, default: [:]]["name"] = name
            }
        }
        rows = try order.compactMap { id in
            guard let old = tree.tasks[id], let edit = grouped[id] else { return nil }
            let name = edit["name"] as? String
            let target = edit["target"] as? Int
            let rename = name != nil && name != old.name
            let resize = target != nil && target != old.target
            guard rename || resize else { return nil }
            return Change(id: id, path: try Self.ancestry(id, tree), oldName: rename ? old.name : nil,
                          name: rename ? name : nil, oldTarget: resize ? old.target : nil, target: resize ? target : nil)
        }
    }

    private init(rows: [Change], like other: EditBatch) {
        self.rows = rows
        pagesOnly = other.pagesOnly
        permitsTarget = other.permitsTarget
        permitsTitle = other.permitsTitle
    }

    func selecting(_ ids: Set<String>) -> EditBatch {
        EditBatch(rows: rows.filter { ids.contains($0.id) }, like: self)
    }

    func reversed(in state: Snapshot) throws -> EditBatch {
        let tree = TaskTree(state.tasks)
        return try EditBatch(rows: rows.map { row in
            Change(id: row.id, path: try Self.ancestry(row.id, tree), oldName: row.name,
                   name: row.oldName, oldTarget: row.target, target: row.oldTarget)
        }, like: self)
    }

    func apply(to state: inout Snapshot) throws -> Snapshot.Receipt {
        try require(rows.count <= 100 && Set(rows.map(\.id)).count == rows.count)
        let tree = TaskTree(state.tasks)
        let offsets = Dictionary(uniqueKeysWithValues: state.tasks.enumerated().map { ($1.id,$0) })
        var lines = [String]()
        var tasks = state.tasks
        for row in rows {
            guard let index = offsets[row.id], let task = tree.tasks[row.id], !task.stored,
                  try Self.ancestry(row.id, tree) == row.path,
                  row.oldName == nil || row.oldName == task.name,
                  row.oldTarget == nil || row.oldTarget == task.target else {
                throw LocalFailure("「\(tree.tasks[row.id]?.name ?? row.oldName ?? "目标任务")」已修改、移动或移除，请重新核对。整批未写入。")
            }
            var line = tree.label(row.id)
            if pagesOnly, let old = ChapterText.pageDigits(task.name), let name = row.name,
               let page = ChapterText.pageDigits(name) {
                let path = tree.path(row.id).dropFirst().reversed().compactMap { tree.tasks[$0]?.name }
                let prefix = (path + [ChapterText.section(task.name) ?? task.name]).joined(separator: " › ")
                line = "\(prefix) · 第\(task.name[old])页 → 第\(name[page])页"
            }
            if let name = row.name {
                try require(permitsTitle && row.oldName != nil)
                if pagesOnly {
                    guard let digits = ChapterText.pageDigits(name), let page = Int(name[digits]) else {
                        throw LocalFailure("无法验证新页码。")
                    }
                    try require(try ChapterText.replacingPage(task.name, with: page) == name, "页码外的内容已变化。")
                }
                tasks[index].name = try nameOf(name)
                if !pagesOnly { line += " → " + name }
            }
            if let target = row.target {
                try require(permitsTarget && row.oldTarget != nil && (0...999).contains(target))
                tasks[index].target = target
                line += "（预计 \(task.target) → \(target) 个）"
            }
            try require(row.target != nil || row.name != nil)
            lines.append("修改 · " + line)
        }
        state.tasks = tasks
        return Snapshot.Receipt(added: [:], changes: lines)
    }

    var fields: Fields {
        get throws {
            let data = try JSONEncoder().encode(self)
            guard let dict = try JSONSerialization.jsonObject(with: data) as? Fields else { throw LocalFailure("批次编码失败。") }
            return ["edits":dict]
        }
    }

    static func decode(_ plan: Fields) throws -> EditBatch {
        guard plan.count == 1, let fields = plan["edits"] as? Fields else { throw LocalFailure("编辑批次无效。") }
        return try JSONDecoder().decode(EditBatch.self, from: JSONSerialization.data(withJSONObject: fields))
    }
}
