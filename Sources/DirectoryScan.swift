import Foundation
import Vision
import ImageIO

struct DirectoryScan: Sendable {
    struct Line: Sendable {
        let text: String
        let image: Int
        let box: CGRect
        let confidence: Float
    }
    struct Entry: Sendable {
        let section: String
        let page: Int
        let title: String
        let source: Line
    }

    var entries = [Entry]()
    var titleColumn = [String: Set<String>]()
    var unreadable = Set<String>()

    static func recognize(_ photos: [AssistantPhoto]) async throws -> Self {
        let worker = Task.detached(priority: .userInitiated) {
            var combined = Self(lines: [])
            for (index, photo) in photos.enumerated() {
                try Task.checkCancellation()
                guard let source = CGImageSourceCreateWithData(photo.original as CFData, nil) else {
                    throw LocalFailure("无法打开目录图片。")
                }
                let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceCreateThumbnailWithTransform:true, kCGImageSourceThumbnailMaxPixelSize:12000]
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                    throw LocalFailure("请裁剪目录后重试。")
                }
                // Overlap the strips so a line crossing a crop boundary is seen in full.
                let limit = 2400
                var top = 0
                while top < image.height {
                    try Task.checkCancellation()
                    let y = top
                    let height = min(limit, image.height-y)
                    var lines = [Line]()
                    try autoreleasepool {
                        guard let crop = image.cropping(to: CGRect(x:0, y:y, width:image.width, height:height)) else {
                            throw LocalFailure("无法读取目录分区。")
                        }
                        let request = VNRecognizeTextRequest()
                        request.recognitionLanguages = ["zh-Hans","en-US"]
                        request.recognitionLevel = .accurate
                        request.usesLanguageCorrection = false
                        try VNImageRequestHandler(cgImage: crop).perform([request])
                        for observation in request.results ?? [] {
                            guard let best = observation.topCandidates(1).first else { continue }
                            var rect = observation.boundingBox
                            if y > 0 && rect.maxY > 0.989 { continue }
                            if y + height < image.height && rect.minY < 0.011 { continue }
                            rect.origin.y = (Double(y) + (1-rect.maxY)*Double(height))/Double(image.height)
                            rect.size.height *= Double(height)/Double(image.height)
                            lines.append(Line(text:best.string,image:index+1,box:rect,confidence:best.confidence))
                        }
                    }
                    let part = Self(lines:lines)
                    combined.entries += part.entries
                    combined.titleColumn.merge(part.titleColumn) { $0.union($1) }
                    combined.unreadable.formUnion(part.unreadable)
                    if y+height == image.height { break }
                    top += height - 160
                }
            }
            try Task.checkCancellation()
            return combined
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
    }

    init(lines: [Line]) {
        let ordered = lines.sorted {
            if $0.image != $1.image { return $0.image < $1.image }
            if $0.box.midY != $1.box.midY { return $0.box.midY < $1.box.midY }
            return $0.box.minX < $1.box.minX
        }
        var bands = [[Line]]()
        for line in ordered {
            if let last = bands.last?.first, last.image == line.image,
               abs(last.box.midY-line.box.midY) < min(last.box.height,line.box.height)*0.55 {
                bands[bands.count-1].append(line)
            } else {
                bands.append([line])
            }
        }
        // Use distinct header and cell positions, so a number inside the title
        // cell remains part of that title. Ignore merged or ambiguous cells.
        var columns: (section: CGRect, title: CGRect)?
        var image: Int?
        for band in bands {
            if image != band.first?.image {
                columns = nil
                image = band.first?.image
            }
            if let number = band.first(where: { ["节号","小节号","编号","章节号","序号"].contains($0.text) }),
               let title = band.first(where: { ["新标题","新名称","新任务名","新节名"].contains($0.text) }),
               !number.box.intersects(title.box) {
                columns = (number.box,title.box)
            } else if let columns {
                let keys = band.filter { $0.box.minX < columns.section.maxX && $0.box.maxX > columns.section.minX }
                let cells = band.filter { $0.box.minX < columns.title.maxX && $0.box.maxX > columns.title.minX }
                if keys.count == 1, cells.count == 1, keys[0].box != cells[0].box,
                   let key = ChapterText.section(keys[0].text), key == keys[0].text,
                   min(keys[0].confidence,cells[0].confidence) >= 0.45 {
                    titleColumn[key,default:[]].insert(cells[0].text.trimmingCharacters(in:.whitespacesAndNewlines))
                }
            }
            var fragments = [Line]()
            func flush() {
                guard let first = fragments.first else { return }
                let text = fragments.map(\.text).joined().filter { !$0.isWhitespace }
                    .replacingOccurrences(of:"．",with:".")
                guard let section = ChapterText.section(text), text.hasPrefix(section),
                      let digits = ChapterText.pageDigits(text), let page = Int(text[digits]), page > 0,
                      let marker = text.range(of:"第",options:.backwards,range:text.startIndex..<digits.lowerBound),
                      fragments.allSatisfy({ $0.confidence >= 0.25 }) else {
                    if let section = ChapterText.section(text) { unreadable.insert(section) }
                    else if ChapterText.pageDigits(text) != nil { unreadable.insert("图\(first.image)「\(text.prefix(25))」") }
                    return
                }
                let title = String(text[..<marker.lowerBound].dropFirst(section.count))
                let box = fragments.reduce(first.box) { $0.union($1.box) }
                let source = Line(text:text,image:first.image,box:box,confidence:fragments.map(\.confidence).min() ?? 0)
                entries.append(Entry(section:section,page:page,title:title,source:source))
            }
            for piece in band.sorted(by: { $0.box.minX < $1.box.minX }) {
                if ChapterText.section(piece.text) != nil && !fragments.isEmpty {
                    flush()
                    fragments.removeAll()
                }
                fragments.append(piece)
            }
            flush()
        }
    }
}

struct DirectoryReview {
    let scan: DirectoryScan
    let context: AssistantContext
    let request: String
    var exclusions = Set<String>()
    var corrections = [String:Int]()
    var course: String?
    var skipUnclear = false

    static func relevant(_ text: String) -> Bool {
        if ChapterText.mentions("新建|创建|添加|新增|安排|拆分|只描述|描述这|翻译|改名|重命名|修改标题|新标题列|新名称列|修改预计|改成.+个番茄", in: text) { return false }
        return ChapterText.mentions("页码|起始页|目录|差异|对比|核对|按图|截图|图片|改动|调整|变化|更改|更新", in: text)
    }

    mutating func revise(_ reply: String) -> Bool {
        if ChapterText.mentions("先改能确定|跳过不确定|只改确定|跳过有疑问|只改明确", in: reply) {
            skipUnclear = true
            return true
        }
        let sections = ChapterText.sections(reply)
        if let section = sections.first {
            if ChapterText.mentions("跳过|别动|不改|排除|除外|去掉|保留|先不", in: reply) {
                exclusions.formUnion(sections)
                return true
            }
            if sections.count == 1, let digits = ChapterText.pageDigits(reply), let page = Int(reply[digits]), page > 0,
               scan.entries.contains(where: { $0.section == section || $0.section.split(separator:".").first == section.split(separator:".").first }) {
                corrections[section] = page
                exclusions.remove(section)
                return true
            }
        }
        let roots = context.tree.children[""] ?? []
        let matches = roots.filter { id in
            guard let title = context.tree.tasks[id]?.name else { return false }
            return reply.contains(title)
        }
        if course == nil && matches.count == 1 {
            course = matches[0]
            return true
        }
        return false
    }

    struct Result {
        let batch: EditBatch?
        let issues: [String]
        let notes: [String]
    }

    func resolve() throws -> Result {
        let tree = context.tree
        let chapter = ChapterText.chapter(request)
        let entries = scan.entries.filter { entry in
            chapter.map { entry.section.hasPrefix($0 + ".") } ?? true
        }
        let groups = Dictionary(grouping: entries, by: \.section)
        let sections = Set(groups.keys).union(corrections.keys)
        let chapters = Set(sections.compactMap { $0.split(separator:".").first.map(String.init) })
        let roots = tree.children[""] ?? []
        let mentioned = Set(roots.filter { id in
            guard let name = tree.tasks[id]?.name else { return false }
            return request.contains(name)
        })
        let allowed = course.map { Set([$0]) } ?? mentioned
        var matches = [String:[Todo]]()
        var courses = Set<String>()
        for id in tree.order {
            guard let task = tree.tasks[id], !task.stored, let section = ChapterText.section(task.name),
                  let prefix = section.split(separator:".").first, chapters.contains(String(prefix)),
                  let root = tree.path(id).last, allowed.isEmpty || allowed.contains(root) else { continue }
            matches[section, default: []].append(task)
            if sections.contains(section) && task.parentId != nil { courses.insert(root) }
        }
        if courses.count > 1 {
            let names = courses.compactMap { tree.tasks[$0]?.name }.sorted().joined(separator:"、")
            return Result(batch:nil,issues:["找到同名章节，请指定课程：\(names)"],notes:[])
        }
        guard !sections.isEmpty else {
            return Result(batch:nil,issues:["未读到可核对的节号和页码，请补充清晰目录。"],notes:[])
        }
        let specified = Set(ChapterText.sections(request))
        var issues = [String]()
        var notes = [String]()
        var edits = [Fields]()
        var local = context
        let all = Set(matches.keys).union(sections).union(scan.unreadable).union(specified)
        for section in all.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            if exclusions.contains(section) || (!specified.isEmpty && !specified.contains(section)) { continue }
            guard let rows = matches[section], rows.count == 1, let task = rows.first else {
                issues.append("\(section) 未匹配到唯一任务")
                continue
            }
            let candidates = groups[section] ?? []
            let values = Set(candidates.map(\.page))
            let corrected = corrections[section]
            guard let page = corrected ?? values.first, corrected != nil || (values.count == 1 && !scan.unreadable.contains(section)) else {
                issues.append("\(section) \(values.count > 1 ? "页码冲突" : "缺少清晰页码")")
                continue
            }
            guard let old = ChapterText.pageDigits(task.name) else {
                issues.append("\(section) 原标题没有唯一页码")
                continue
            }
            let compact = task.name.replacingCharacters(in: old, with: "")
                .replacingOccurrences(of: section, with: "")
                .replacingOccurrences(of: #"第\s*页"#, with: "", options: .regularExpression)
                .filter { !$0.isWhitespace && !$0.isPunctuation }
            let titles = candidates.map { $0.title.trimmingCharacters(in: .punctuationCharacters) }
            if corrected == nil && !titles.allSatisfy({ !$0.isEmpty && compact == $0.filter { !$0.isPunctuation } }) {
                issues.append("\(section) 节名需要核对")
                continue
            }
            if Int(task.name[old]) == page { continue }
            guard let key = local.authorize(task.id) else { throw LocalFailure("任务已变化。") }
            edits.append(["op":"edit","id":key,"page":page])
            let weak = candidates.contains { $0.source.confidence < 0.45 }
            let source = corrected != nil ? "手动修正" : "图" + String(candidates[0].source.image) + (weak ? " · 请复核" : "")
            notes.append(source)
        }
        if !issues.isEmpty && !skipUnclear { return Result(batch:nil,issues:issues,notes:notes) }
        if edits.isEmpty { return Result(batch:nil,issues:issues,notes:[]) }
        let batch = try EditBatch(actions:edits,context:local,request:"只更新页码")
        return Result(batch:batch,issues:issues,notes:notes)
    }
}
