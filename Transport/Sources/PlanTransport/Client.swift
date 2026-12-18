import Foundation
import OpenAI

public struct ToolCall:Sendable, Equatable {
    public let id:String
    public let name:String
    public let arguments:String
    public init(_ id:String,_ name:String,_ arguments:String) {
        self.id=id;self.name=name;self.arguments=arguments
    }
}

public struct ToolAnswer:Sendable {
    public let text:String
    public let calls:[ToolCall]
    public init(_ text:String,calls:[ToolCall]=[]) {self.text=text;self.calls=calls}
}

public enum TransportFailure:Error {
    case response(Int)
    case invalidReply
    case truncated
}

// Only adapt the vendor-specific options. The SDK constructs the multimodal
// messages, tool schemas, authentication header and completion responses.
private final class Options:OpenAIMiddleware,@unchecked Sendable {
    private let lock=NSLock()
    private var code=0
    var status:Int {lock.withLock {code}}
    func intercept(request:URLRequest) -> URLRequest {
        var adjusted=request
        if let data=request.httpBody,var object=try? JSONSerialization.jsonObject(with:data) as? [String:Any] {
            object["thinking"]=["type":"disabled"]
            object["max_tokens"]=8192
            adjusted.httpBody=try? JSONSerialization.data(withJSONObject:object)
        }
        return adjusted
    }
    func intercept(response:URLResponse?,request:URLRequest,data:Data?)->(response:URLResponse?,data:Data?){
        lock.withLock {code=(response as? HTTPURLResponse)?.statusCode ?? 0}
        return (response,data)
    }
}

private final class NoRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {completionHandler(nil)}
}

public actor DeepSeekSession {
    private typealias Message=ChatQuery.ChatCompletionMessageParam
    private let client:OpenAI
    private let transport:URLSession
    private let options=Options()
    private var messages:[Message]
    private let tools:[ChatQuery.ChatCompletionToolParam]

    public init(key:String,system:String,history:[(Bool,String,[Data])],text:String,photos:[Data],
                definitions:Data,testingProtocol:URLProtocol.Type?=nil) throws {
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil
        config.httpCookieStorage=nil
        config.urlCredentialStorage=nil
        config.timeoutIntervalForResource=135
        if let testingProtocol { config.protocolClasses=[testingProtocol] }
        let session=URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
        self.transport=session
        self.client=OpenAI(configuration:.init(token:key,host:"api.deepseek.com",basePath:"",timeoutInterval:120),
                           session:session,middlewares:[options])
        var list:[Message]=[.system(.init(content:.textContent(system)))]
        func userMessage(_ text:String,_ photos:[Data])->Message {
            var parts:[Message.UserMessageParam.Content.ContentPart]=[.text(.init(text:text))]
            for jpeg in photos {
                let uri="data:image/jpeg;base64,"+jpeg.base64EncodedString()
                parts.append(.image(.init(imageUrl:.init(url:uri,detail:nil))))
            }
            return .user(.init(content:.contentParts(parts)))
        }
        for (isUser,entry,images) in history {
            if isUser {list.append(userMessage(entry,images))}
            else {list.append(.assistant(.init(content:.textContent(entry))))}
        }
        list.append(userMessage(text,photos))
        messages=list
        tools=try JSONDecoder().decode([ChatQuery.ChatCompletionToolParam].self,from:definitions)
    }
    deinit {transport.finishTasksAndInvalidate()}

    public func complete(final:Bool=false) async throws -> ToolAnswer {
        let choice:ChatQuery.ChatCompletionFunctionCallOptionParam = final ? .none:.auto
        let query=ChatQuery(messages:messages,model:"deepseek-flash",toolChoice:choice,tools:tools)
        do {
            let result = try await client.chats(query:query)
            guard let first=result.choices.first else {throw TransportFailure.invalidReply}
            guard first.finishReason=="stop" || first.finishReason=="tool_calls" else {throw TransportFailure.truncated}
            let message=first.message
            let text=message.content?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            let calls=message.toolCalls ?? []
            guard !calls.isEmpty || !text.isEmpty, calls.count<=24,
                  Set(calls.map(\.id)).count==calls.count,
                  calls.allSatisfy({!$0.id.isEmpty && $0.id.count<512}) else {throw TransportFailure.invalidReply}
            if !calls.isEmpty {
                guard !final else {throw TransportFailure.invalidReply}
                messages.append(.assistant(.init(content:text.isEmpty ? nil:.textContent(text),
                                                   reasoningContent:message.reasoning,toolCalls:calls)))
            }
            return ToolAnswer(text,calls:calls.map{ToolCall($0.id,$0.function.name,$0.function.arguments)})
        } catch {
            if Task.isCancelled {throw CancellationError()}
            if let known=error as? TransportFailure {throw known}
            if let network=error as? URLError {throw network}
            if options.status >= 400 {throw TransportFailure.response(options.status)}
            throw TransportFailure.invalidReply
        }
    }

    public func result(_ content:String,for call:ToolCall) {
        messages.append(.tool(.init(content:.textContent(content),toolCallId:call.id)))
    }
}
