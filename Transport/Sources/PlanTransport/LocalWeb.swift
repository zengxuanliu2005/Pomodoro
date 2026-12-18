import Foundation
import NIOCore
import NIOPosix
import NIOHTTP1

/// A listener is created only by the native "Open web" action. A random capability
/// is handed off in a fragment, never sent in an HTTP URL, cookie or referrer.
public actor LocalWeb {
    public typealias Handler = @Sendable (Data?) async -> (Int,Data)
    private let handler:Handler
    private let assets:URL
    private var group:MultiThreadedEventLoopGroup?
    private var listener:Channel?
    private var clients=[ObjectIdentifier:Response]()
    private var idle:Task<Void,Never>?
    private var heartbeat:Task<Void,Never>?
    private let timeout:UInt64
    private var secret=""
    private var origin=""
    private var opening=false
    private var terminated=false
    private enum Failure:Error {case unavailable}

    public init(assets:URL,timeoutSeconds:UInt64=20,handler:@escaping Handler) {
        self.assets=assets;self.handler=handler
        timeout=timeoutSeconds*1_000_000_000
    }

    public func open()async throws->URL {
        guard !opening,!terminated else {throw Failure.unavailable}
        if listener==nil {
            opening=true
            defer {opening=false}
            let threads=MultiThreadedEventLoopGroup(numberOfThreads:1)
            do {
                let channel=try await ServerBootstrap(group:threads)
                    .childChannelInitializer{[weak self] channel in
                        guard let self else{return channel.close()}
                        return channel.pipeline.configureHTTPServerPipeline(withErrorHandling:true)
                            .flatMap{channel.pipeline.addHandler(RequestHandler(host:self))}
                    }.bind(host:"127.0.0.1",port:0).get()
                guard let port=channel.localAddress?.port,!terminated else {
                    try? await channel.close().get()
                    throw Failure.unavailable
                }
                group=threads;listener=channel
                origin="http://127.0.0.1:\(port)"
                secret=UUID().uuidString+UUID().uuidString
                heartbeat=Task { [weak self] in
                    while !Task.isCancelled {
                        do {try await Task.sleep(nanoseconds:12_000_000_000)} catch{return}
                        await self?.ping()
                    }
                }
            } catch {
                try? await threads.shutdownGracefully()
                throw error
            }
        }
        if clients.isEmpty {armIdle(initial:true)}
        guard let link=URL(string:origin+"/#"+secret) else {throw Failure.unavailable}
        return link
    }
    public var running:Bool {listener != nil}
    public func broadcast(_ data:Data) {
        for client in clients.values {client.event(data)}
    }
    private func ping() {
        for client in clients.values {client.send(Data(": keepalive\n\n".utf8))}
    }
    private func armIdle(initial:Bool=false) {
        idle?.cancel()
        let wait=initial ? max(timeout,60_000_000_000) : timeout
        idle=Task { [weak self] in
            do {try await Task.sleep(nanoseconds:wait)} catch{return}
            await self?.expire()
        }
    }
    private func expire()async {
        if !Task.isCancelled && clients.isEmpty {await close()}
    }
    fileprivate func detach(_ id:ObjectIdentifier) {
        if clients.removeValue(forKey:id) != nil && clients.isEmpty {armIdle()}
    }
    public func close(permanent:Bool=false)async {
        if permanent {terminated=true}
        idle?.cancel();heartbeat?.cancel()
        idle=nil;heartbeat=nil
        let previous=listener,threads=group
        listener=nil;group=nil;origin="";secret=""
        for client in clients.values {client.exit(desktop:!permanent)}
        clients.removeAll()
        try? await previous?.close().get()
        try? await threads?.shutdownGracefully()
    }

    private static let resources=["/":"text/html","/bridge.js":"text/javascript","/tree.js":"text/javascript","/summary.js":"text/javascript",
                                  "/calendar.js":"text/javascript","/app.js":"text/javascript",
                                  "/style.css":"text/css","/tomato.svg":"image/svg+xml"]
    fileprivate func handle(_ head:HTTPRequestHead,_ bytes:Data,_ response:Response)async {
        let route=head.uri
        guard listener != nil,head.headers["host"] == [String(origin.dropFirst(7))],
              head.headers["origin"].allSatisfy({$0==origin}) else {response.reply(403);return}
        if head.method == .GET,let type=Self.resources[route] {
            let name=route=="/" ? "index.html":String(route.dropFirst())
            guard let bytes=try? Data(contentsOf:assets.appendingPathComponent(name)) else{response.reply(404);return}
            response.reply(200,bytes,type);return
        }
        guard !secret.isEmpty,head.headers["authorization"]==["Bearer "+secret] else{response.reply(403);return}
        if head.method == .GET && route=="/api/events" {
            guard response.channel.isActive else{return}
            idle?.cancel()
            let id=response.id
            clients[id]=response
            response.beginStream()
            response.channel.closeFuture.whenComplete{ [weak self] _ in Task {await self?.detach(id)} }
            let (code,data)=await handler(nil)
            guard clients[id] != nil else{return}
            if code==200 {response.event(data)} else {response.exit(desktop:true)}
            return
        }
        if head.method == .GET && route=="/api/state" {
            let (code,data)=await handler(nil);response.reply(code,data);return
        }
        guard head.method == .POST,head.headers["origin"]==[origin],head.headers["content-type"]==["application/json"] else {
            response.reply(403);return
        }
        if route=="/api/exit" {
            response.reply(200,Data(#"{"desktop":true}"#.utf8))
            for client in clients.values {client.exit(desktop:true)}
            return
        }
        guard route=="/api/action" else {response.reply(404);return}
        let (code,data)=await handler(bytes)
        response.reply(code,data)
    }
}

private final class Response:@unchecked Sendable {
    let channel:Channel
    var id:ObjectIdentifier{ObjectIdentifier(channel)}
    init(_ ch:Channel){channel=ch}
    private func head(_ status:Int,_ contentType:String,_ length:Int?=nil)->HTTPResponseHead {
        var h=HTTPHeaders()
        h.add(name:"Content-Type",value:contentType+"; charset=utf-8")
        h.add(name:"Cache-Control",value:"no-store")
        h.add(name:"Referrer-Policy",value:"no-referrer")
        h.add(name:"X-Content-Type-Options",value:"nosniff")
        h.add(name:"Cross-Origin-Resource-Policy",value:"same-origin")
        h.add(name:"Content-Security-Policy",value:"default-src 'self'; frame-ancestors 'none'; style-src 'self' 'unsafe-inline'; base-uri 'none'; form-action 'self'")
        if let length {
            h.add(name:"Content-Length",value:String(length));h.add(name:"Connection",value:"close")
        } else {h.add(name:"Transfer-Encoding",value:"chunked")}
        return HTTPResponseHead(version:.http1_1,status:HTTPResponseStatus(statusCode:status),headers:h)
    }
    private func body(_ data:Data)->HTTPServerResponsePart {
        .body(.byteBuffer(ByteBuffer(bytes:data)))
    }
    private func end(){
        channel.writeAndFlush(HTTPServerResponsePart.end(nil)).whenComplete{[channel] _ in channel.close(promise:nil)}
    }
    func reply(_ code:Int,_ bytes:Data=Data(),_ type:String="application/json") {
        channel.eventLoop.execute { [self] in
            channel.write(HTTPServerResponsePart.head(head(code,type,bytes.count)),promise:nil)
            if !bytes.isEmpty {channel.write(body(bytes),promise:nil)}
            end()
        }
    }
    func beginStream(){
        channel.eventLoop.execute{ [self] in
            channel.writeAndFlush(HTTPServerResponsePart.head(head(200,"text/event-stream")),promise:nil)
        }
    }
    func send(_ data:Data){
        channel.eventLoop.execute { [self] in
            guard channel.isWritable else{channel.close(promise:nil);return}
            channel.writeAndFlush(body(data),promise:nil)
        }
    }
    func event(_ data:Data){
        send(Data("data: ".utf8)+data+Data("\n\n".utf8))
    }
    func exit(desktop:Bool){
        channel.eventLoop.execute { [self] in
            let msg="event: exit\ndata: {\"desktop\":\(desktop)}\n\n"
            channel.write(body(Data(msg.utf8)),promise:nil)
            end()
        }
    }
}

private final class RequestHandler:ChannelInboundHandler,@unchecked Sendable {
    typealias InboundIn=HTTPServerRequestPart
    private let host:LocalWeb
    private var head:HTTPRequestHead?
    private var bytes=Data()
    private var complete=false
    init(host:LocalWeb){self.host=host}
    func channelActive(context:ChannelHandlerContext) {
        let channel=context.channel
        channel.eventLoop.scheduleTask(in:.seconds(12)){ [weak self] in
            if let self,!self.complete {channel.close(promise:nil)}
        }
        context.fireChannelActive()
    }
    func channelRead(context:ChannelHandlerContext,data:NIOAny) {
        guard !complete else{return}
        switch unwrapInboundIn(data) {
        case .head(let request):head=request
        case .body(let buffer):
            guard bytes.count+buffer.readableBytes<=128*1024 else {
                complete=true;Response(context.channel).reply(413);return
            }
            bytes.append(contentsOf:buffer.readableBytesView)
        case .end:
            complete=true
            guard let head else{context.close(promise:nil);return}
            let response=Response(context.channel)
            Task { [host,bytes] in await host.handle(head,bytes,response) }
        }
    }
    func errorCaught(context:ChannelHandlerContext,error:Error){context.close(promise:nil)}
}
