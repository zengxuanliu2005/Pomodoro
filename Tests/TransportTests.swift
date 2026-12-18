import Foundation
import PlanTransport

private final class LocalDeepSeek: URLProtocol {
    static var calls=0
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest {request}
    override func stopLoading() {}
    override func startLoading() {
        precondition(request.url?.host=="api.deepseek.com")
        precondition(request.url?.path=="/chat/completions")
        precondition(request.value(forHTTPHeaderField:"Authorization")=="Bearer unit-fixture")
        var bytes=request.httpBody ?? Data()
        if let stream=request.httpBodyStream {
            stream.open()
            var buffer=[UInt8](repeating:0,count:4096)
            while true {
                let len=stream.read(&buffer,maxLength:buffer.count)
                if len<=0 {break}
                bytes.append(contentsOf:buffer.prefix(len))
            }
            stream.close()
        }
        let body=try! JSONSerialization.jsonObject(with:bytes) as! [String:Any]
        let messages=body["messages"] as! [[String:Any]]
        let user=messages.last{$0["role"] as? String=="user"}!
        let parts=user["content"] as! [[String:Any]]
        precondition(body["model"] as? String=="deepseek-flash")
        precondition((body["thinking"] as? [String:String])?["type"]=="disabled")
        if Self.calls==3 {
            let users=messages.filter{$0["role"] as? String=="user"}
            let original=users.first?["content"] as? [[String:Any]]
            precondition(original?.count==3 && original?[2]["type"] as? String=="image_url")
            precondition(parts.count==1 && parts[0]["text"] as? String=="是的")
        } else {
            precondition(parts.count==3 && (parts[0]["text"] as! String).contains("复习"))
            for index in 1...2 {
                precondition(parts[index]["type"] as? String=="image_url")
                precondition(((parts[index]["image_url"] as! [String:Any])["url"] as! String).hasPrefix("data:image/jpeg;base64,"))
            }
        }
        let definitions=body["tools"] as! [[String:Any]]
        precondition(definitions.count==4)
        precondition(!String(decoding:bytes,as:UTF8.self).contains("unit-fixture"))
        let i=Self.calls
        Self.calls+=1
        var response:[String:Any]=["role":"assistant","content":NSNull()]
        if i==0 {
            precondition(messages.last?["role"] as? String=="user")
            response["tool_calls"]=[["id":"read-1","type":"function","function":["name":"read_pomodoro","arguments":"{}"]] as [String:Any]]
        } else if i==1 {
            precondition(messages.last?["tool_call_id"] as? String=="read-1")
            precondition(messages.last?["role"] as? String=="tool")
            response["tool_calls"]=[["id":"plan-1","type":"function","function":["name":"apply_plan","arguments":AssistantChat.example]] as [String:Any]]
        } else if i==3 {
            response["content"]="已核对截图"
        } else {
            precondition(body["tool_choice"] as? String=="none")
            precondition(messages.last?["tool_call_id"] as? String=="plan-1")
            precondition(messages.last?["content"] as? String=="SUCCESS")
            response["content"]="复习计划已安排"
        }
        let choice:[String:Any]=["index":0,"message":response,"finish_reason":i<2 ? "tool_calls":"stop"]
        let result:[String:Any]=["id":"test","object":"chat.completion","created":1234,"model":"deepseek-flash","choices":[choice]]
        let rep=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"application/json"])!
        client?.urlProtocol(self,didReceive:rep,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:try! JSONSerialization.data(withJSONObject:result))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor func verifyAssistant() async throws {
    var state=Snapshot()
    state.tasks=[Todo(id:"private",name:"不可发送的任务",target:1,pomos:0,done:false,archived:true),
                 Todo(id:"active",name:"今日复习",target:1,pomos:0,done:false)]
    let event=EventItem(id:"e",title:"例会",time:"09:00",detail:"不可发送详情",version:"1")
    let now=Date()
    state.history[now.dayKey]=DayInfo(events:[event],note:"不可发送备注")
    let context=try AssistantContext(state,now:now)
    precondition(context.json.contains("今日复习") && context.json.contains("例会") && context.json.contains("09:00"))
    precondition(!context.json.contains("不可发送"))
    let image=try AssistantPhoto.prepare(Data(contentsOf:URL(fileURLWithPath:"Resources/Pomodoro.icns")))
    precondition(image.jpeg.prefix(2)==Data([255,216]))
    let text="按目录复习，专注40min，小休10min，大休20min"
    let conversation=try DeepSeek.conversation(key:"unit-fixture",context:context,turns:[],text:text,photos:[image,image],testingProtocol:LocalDeepSeek.self)
    let read=try await conversation.complete()
    precondition(read.calls.first?.name=="read_pomodoro")
    await conversation.result(context.json,for:read.calls[0])
    let response=try await conversation.complete()
    let plan=try ToolPlan(calls:response.calls,context:context,request:text)
    precondition((plan.changes["settings"] as? [String:Int])==["focus":40,"short":10,"long":20])
    precondition((plan.changes["actions"] as? [[String:Any]])?.count==3)
    await conversation.result("SUCCESS",for:response.calls[0])
    let done=try await conversation.complete(final:true)
    precondition(done.text=="复习计划已安排" && done.calls.isEmpty && LocalDeepSeek.calls==3)
    let turns=[ChatTurn(user:true,text:text,photoCount:2,images:[image.jpeg,image.jpeg]),
               ChatTurn(user:false,text:"按截图更新吗？")]
    let followUp=try DeepSeek.conversation(key:"unit-fixture",context:context,turns:turns,text:"是的",photos:[],testingProtocol:LocalDeepSeek.self)
    let confirmation=try await followUp.complete()
    precondition(confirmation.text=="已核对截图")
    for bad in [ToolCall("x","secret","{}"),ToolCall("z","control_timer",#"{"timer":"start"}"#),
                ToolCall("y","apply_plan",#"{"actions":[{"op":"delete","id":"t1"}]}"#),
                ToolCall("n","apply_plan","{")] {
        do {_=try ToolPlan(calls:[bad],context:context,request:text);fatalError("应拒绝越权或损坏的工具调用")} catch {}
    }
    let combined=try ToolPlan(calls:[ToolCall("a","configure_cycle",#"{"settings":{"short":10}}"#),ToolCall("b","control_timer",#"{"timer":"pause"}"#)],context:context,request:"暂停并把短休调为10分钟")
    precondition(combined.changes["timer"] as? String=="pause")
    print("Swift SDK 离线实测通过，同条文字和双图、读取工具、执行计划、回传、拒绝越权和多工具合并。")
}
