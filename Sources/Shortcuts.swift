import Foundation

// Only a user-enabled scene invokes these explicitly named shortcuts. Both
// commands must also check the current Focus in Shortcuts, to avoid races.
@MainActor final class FocusShortcuts {
    struct Target:Equatable { let name:String; let end:Date }
    let directory:URL
    var onChange:((String)->Void)?
    private(set) var owned:Target?
    private(set) var working=false
    private var requested:Target?
    private var generation=0
    init(directory:URL) {self.directory=directory}
    func request(_ target:Target?){
        requested=target
        generation+=1
        guard !working else{return}
        working=true
        Task {
            defer {working=false}
            var handled=0
            while handled != generation {
                handled=generation
                let desired=requested
                do {
                    if let old=owned,old != desired {
                        let status=try await run("番茄钟-查询")
                        if status == old.name {
                            _ = try await run("番茄钟-结束",old)
                            onChange?("已发送结束专注请求")
                        } else {onChange?("保留现有系统模式")}
                        owned=nil
                    }
                    guard let desired,desired==requested,desired.end>Date(),owned==nil else{continue}
                    let existing=try await run("番茄钟-查询")
                    guard existing=="NONE" else {
                        onChange?(existing.isEmpty ? "无法确认系统模式，未更改" : "保留现有系统模式")
                        continue
                    }
                    guard desired==requested,desired.end>Date() else{continue}
                    let result=try await run("番茄钟-开始",desired)
                    if result=="STARTED" {
                        owned=desired
                        onChange?("系统专注已联动")
                    } else {onChange?("未确认启用，请检查快捷指令")}
                } catch {
                    owned=nil
                    onChange?("未能确认系统模式，请检查快捷指令或手动恢复。")
                }
            }
        }
    }
    private func run(_ name:String,_ target:Target?=nil) async throws ->String {
        #if PREVIEW || UNIT_TEST
        throw LocalFailure("测试环境禁用快捷指令")
        #else
        let root = directory
        return try await Task.detached(priority:.utility){
            let process = Process()
            process.executableURL=URL(fileURLWithPath:"/usr/bin/shortcuts")
            let output=Pipe()
            process.standardOutput=output
            process.standardError=FileHandle.nullDevice
            process.standardInput=FileHandle.nullDevice
            var args=["run",name]
            var input:URL?
            defer{if let input {try? FileManager.default.removeItem(at:input)}}
            if let target {
                let file=root.appendingPathComponent("focus-\(UUID().uuidString).json")
                let payload=["name":target.name,"end":ISO8601DateFormatter().string(from:target.end)]
                try JSONEncoder().encode(payload).write(to:file,options:.atomic)
                input=file
                args+=["-i",file.path]
            }
            process.arguments=args
            try process.run()
            let data=output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus==0 else {throw LocalFailure("快捷指令未成功执行")}
            return String(decoding:data,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        }.value
        #endif
    }
}
