import Foundation
import PlanTransport
import SQLite3

struct WebTestClient:Sendable {
    let origin:String
    let secret:String
    let session:URLSession
    init(_ link:URL) {
        origin="http://127.0.0.1:\(link.port!)"
        secret=link.fragment!
        let cfg=URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest=8
        cfg.connectionProxyDictionary=[:]
        cfg.httpMaximumConnectionsPerHost=24
        session=URLSession(configuration:cfg)
    }
    func request(_ path:String,_ bytes:Data?=nil,token:String?=nil,site:String?=nil)->URLRequest {
        var r=URLRequest(url:URL(string:origin+path)!)
        r.setValue("Bearer "+(token ?? secret),forHTTPHeaderField:"Authorization")
        if let bytes {
            r.httpMethod="POST";r.httpBody=bytes
            r.setValue("application/json",forHTTPHeaderField:"Content-Type")
            r.setValue(site ?? origin,forHTTPHeaderField:"Origin")
        }
        return r
    }
    func call(_ path:String,_ data:Data?=nil,token:String?=nil,site:String?=nil)async throws->(Int,Data) {
        let (bytes,response)=try await session.data(for:request(path,data,token:token,site:site))
        return ((response as! HTTPURLResponse).statusCode,bytes)
    }
}
func checkWeb(_ engine:Engine)async throws {
    let root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Web")
    let web=LocalWeb(assets:root,timeoutSeconds:1){data in await engine.webRequest(data)}
    let off=await web.running
    precondition(!off)
    let link=try await web.open()
    let client=WebTestClient(link)
    let again=try await web.open()
    precondition(again==link)
    for path in ["/","/bridge.js","/app.js","/summary.js","/calendar.js","/tree.js","/style.css","/tomato.svg"] {
        let (status,bytes)=try await client.call(path)
        precondition(status==200 && !bytes.isEmpty && !String(decoding:bytes,as:UTF8.self).contains(client.secret))
    }
    let (locked,_)=try await client.call("/api/state",token:"invalid")
    let (blocked,_)=try await client.call("/api/action",Data("{}".utf8),site:"http://invalid.test")
    let (privateFile,_)=try await client.call("/data/state.json")
    let (tooLarge,_)=try await client.call("/api/action",Data(repeating:32,count:128*1024+1))
    precondition(locked==403 && blocked==403 && privateFile != 200 && tooLarge==413)
    let (before,bytes)=try await client.call("/api/state")
    let snapshot=try JSONDecoder().decode(Snapshot.self,from:bytes)
    precondition(before==200 && snapshot.playAlert==false && snapshot.tasks.count==3)
    let (sse,r)=try await client.session.bytes(for:client.request("/api/events"))
    var stream=sse.lines.makeAsyncIterator()
    let first=try await stream.next()
    precondition((r as! HTTPURLResponse).statusCode==200 && first?.hasPrefix("data: ")==true)

    let forward=Task {
        for await next in engine.updates {
            if next.revision>snapshot.revision,let encoded=try? next.browserData(){await web.broadcast(encoded)}
        }
    }
    defer {forward.cancel()}
    let task=snapshot.tasks[1]
    let edits=try (0..<24).map{i in try JSONSerialization.data(withJSONObject:
        ["type":"edit","revision":snapshot.revision,"name":"编辑 \(i)","target":i,"id":task.id] as Fields)}
    let statuses=try await withThrowingTaskGroup(of:Int.self){group in
        for (i,bytes) in edits.enumerated() {
            group.addTask{
                if i.isMultiple(of:2) {
                    do {_=try await engine.execute(bytes,from:.native);return 200}
                    catch is Outdated {return 409}
                }
                let (code,reply)=try await client.call("/api/action",bytes)
                if code==409 {
                    let obj=try JSONSerialization.jsonObject(with:reply) as! Fields
                    precondition((obj["state"] as? Fields)?["revision"] as? Int == snapshot.revision+1)
                }
                return code
            }
        }
        var values=[Int]()
        for try await code in group {values.append(code)}
        return values
    }
    precondition(statuses.filter{$0==200}.count==1 && statuses.filter{$0==409}.count==23)
    let line=try await stream.next()
    let update=try JSONDecoder().decode(Snapshot.self,from:Data(line!.dropFirst(6).utf8))
    precondition(update.revision==snapshot.revision+1 && update.tasks[1].name=="编辑 \(update.tasks[1].target)")
    print("真实 HTTP 与 Swift 并发修改同一任务 24 次，1 次提交，23 次冲突，SSE 结果一致。")
    let (exit,_)=try await client.call("/api/exit",Data("{}".utf8))
    let end=try await stream.next()
    precondition(exit==200 && end=="event: exit")
    try await Task.sleep(for:.milliseconds(1600))
    let stopped=await web.running
    precondition(!stopped)
    let second=WebTestClient(try await web.open())
    let (expired,_)=try await second.call("/api/state",token:client.secret)
    precondition(expired==403)
    let (reconnected,_)=try await second.call("/api/state")
    precondition(reconnected==200)
    await web.close(permanent:true)
    client.session.invalidateAndCancel();second.session.invalidateAndCancel()
    print("静态资源、跨站限制、超长输入、断开、闲置停服和凭证轮换通过。")
}

