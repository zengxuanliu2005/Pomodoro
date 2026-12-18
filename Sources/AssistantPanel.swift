import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct AssistantPresentation: ViewModifier {
    @ObservedObject var chat: AssistantChat
    @EnvironmentObject private var store: Store
    @AppStorage("assistantSidebar") private var sidebar = false
    @State private var shift = CGSize.zero
    @GestureState private var liveShift = CGSize.zero

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                if !sidebar && chat.open {
                    floatingPanel
                } else if !chat.open && !store.immersive && !sidebar {
                    Button { chat.open = true } label: {
                        HStack(spacing: 6) {
                            if chat.busy { ProgressView().controlSize(.small) }
                            else { Image(systemName: "sparkles").foregroundStyle(Color.tomato) }
                            Text("AI 助手").font(.headline)
                        }
                        .padding(.horizontal, 14).frame(height: 38)
                        .background(.regularMaterial, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                    }.buttonStyle(.plain).help("打开 AI 助手   ⌘J").padding(16)
                }
            }
            .inspector(isPresented: Binding(
                get: { sidebar && chat.open },
                set: { if sidebar { chat.open = $0 } }
            )) {
                AssistantPanel(chat: chat, sidebar: true)
                    .inspectorColumnWidth(min: 310, ideal: 356, max: 490)
            }
            .onAppear { if sidebar && !store.immersive { chat.open = true } }
            .onChange(of: sidebar) { chat.open = !store.immersive }
            .onChange(of: store.immersive) { _, active in
                if active { chat.open = false }
            }
    }

    private var floatingPanel: some View {
        GeometryReader { geometry in
            let width = min(432, max(0, geometry.size.width - 32))
            let height = min(645, max(0, geometry.size.height - 32))
            let minX = min(0, width + 32 - geometry.size.width)
            let minY = min(0, height + 32 - geometry.size.height)
            let x = min(0, max(minX, shift.width + liveShift.width))
            let y = min(0, max(minY, shift.height + liveShift.height))
            let drag = DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .updating($liveShift) { value, state, _ in state = value.translation }
                .onEnded { value in
                    shift = CGSize(width: min(0, max(minX, shift.width + value.translation.width)),
                                   height: min(0, max(minY, shift.height + value.translation.height)))
                }
            AssistantPanel(chat: chat, sidebar: false, drag: AnyGesture(drag))
                .frame(width: width, height: height)
                .clipShape(.rect(cornerRadius: 20))
                .shadow(color: .black.opacity(0.17), radius: 20, y: 6)
                .offset(x: x, y: y)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(16)
        }
    }
}

private struct AssistantPanel: View {
    @ObservedObject var chat: AssistantChat
    let sidebar: Bool
    var drag: AnyGesture<DragGesture.Value>?
    @EnvironmentObject private var store: Store
    @State private var clear = false
    @State private var imagePreview: NSImage?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            timeline
            composer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(sidebar ? Color(nsColor: .windowBackgroundColor) : Color.paper)
        .overlay {
            if chat.dropTarget {
                RoundedRectangle(cornerRadius: sidebar ? 0 : 20).strokeBorder(Color.tomato, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $chat.dropTarget, perform: drop)
        .onAppear { chat.refreshKeyStatus() }
        .sheet(isPresented: Binding(get: { imagePreview != nil }, set: { if !$0 { imagePreview = nil } })) {
            if let imagePreview {
                VStack {
                    Image(nsImage: imagePreview).resizable().scaledToFit()
                    Button("关闭") { self.imagePreview = nil }.keyboardShortcut(.cancelAction)
                }.padding().frame(width: 550, height: 510)
            }
        }
        .alert("清空本次对话？", isPresented: $clear) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { chat.resetConversation() }
        } message: { Text("将清除对话、草稿和撤销入口。已保存的任务会保留。") }
    }

    private func control(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }.iconLabel(title)
    }

    private var header: some View {
        HStack(spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(Color.tomato).accessibilityHidden(true)
                Text("AI 助手").font(sidebar ? .title3.bold() : .headline)
                #if PREVIEW
                Text("预览").foregroundStyle(.secondary)
                #endif
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle()).gesture(drag)
            control("square.and.pencil", "新对话") {
                if chat.messages.isEmpty && chat.photos.isEmpty && chat.draft.isEmpty { chat.resetConversation() }
                else { clear = true }
            }.disabled(chat.busy)
            if !sidebar {
                control("minus", "收起 AI 助手") { chat.open = false }
            }
        }.padding(.leading, 16).padding(.trailing, 10).frame(height: sidebar ? 44 : 48)
    }
    private var timeline:some View {
        ScrollViewReader{ proxy in
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    ForEach(chat.messages){ entry in
                        bubble(entry)
                    }
                    if chat.busy {
                        HStack(spacing:8){
                            ProgressView().controlSize(.small)
                            Text(chat.progress).foregroundStyle(.secondary)
                        }
                    }
                    if let issue=chat.error {
                        Text(issue).font(.callout).foregroundStyle(.orange).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    }
                    Color.clear.frame(height:2).id("chatEnd")
                }.frame(maxWidth:.infinity,alignment:.leading).padding(18)
            }
            .onAppear{if !chat.messages.isEmpty {proxy.scrollTo("chatEnd")}}
            .onChange(of:chat.messages.count){_,_ in proxy.scrollTo("chatEnd",anchor:.bottom)}
            .onChange(of:chat.busy){_,_ in proxy.scrollTo("chatEnd",anchor:.bottom)}
            .onChange(of:chat.error){_,_ in proxy.scrollTo("chatEnd",anchor:.bottom)}
        }
    }
    @ViewBuilder private func changeList(_ lines: [String], pending: UUID? = nil) -> some View {
        let rows = ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
            HStack(alignment: .top, spacing: 6) {
                Text(line).textSelection(.enabled).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let pending {
                    Button { chat.exclude(index, from: pending, store: store) } label: {
                        Image(systemName: "minus.circle").foregroundStyle(.secondary)
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                    }.iconLabel("从本批跳过第 \(index+1) 项").disabled(chat.busy)
                }
            }
        }
        if lines.count > 6 {
            DisclosureGroup("查看 \(lines.count) 条明细") {
                VStack(alignment: .leading, spacing: 8) { rows }
            }
        } else {
            rows
        }
    }

    private func bubble(_ turn:ChatTurn)->some View {
        VStack(alignment:.leading,spacing:8){
            if !turn.images.isEmpty {
                HStack {
                    ForEach(Array(turn.images.enumerated()), id: \.offset) { index, bytes in
                        if let image = NSImage(data: bytes) {
                            Button { imagePreview = image } label: {
                                Image(nsImage: image).resizable().scaledToFill().frame(width: 42,height: 42)
                                    .clipShape(.rect(cornerRadius: 6))
                            }.iconLabel("查看第 \(index+1) 张截图")
                        }
                    }
                }
            } else if turn.photoCount>0 {
                Label("\(turn.photoCount) 张截图",systemImage:"photo").font(.caption).foregroundStyle(.secondary)
            }
            Text(turn.text).textSelection(.enabled).fixedSize(horizontal:false,vertical:true).lineSpacing(3)
            if !turn.proposed.isEmpty {
                Divider()
                if let pending = chat.proposal, pending.id == turn.id {
                    changeList(turn.proposed, pending: pending.plan.edits == nil ? nil : turn.id)
                } else {
                    DisclosureGroup("查看当时的提议") { changeList(turn.proposed) }
                }
                if chat.proposal?.id == turn.id {
                    HStack {
                        Button("取消") { chat.discardProposal() }
                        Button("确认修改") { chat.confirm(store) }.buttonStyle(.borderedProminent)
                    }.disabled(chat.busy)
                }
            }
            if !turn.details.isEmpty {
                Divider()
                Label("已应用",systemImage:"checkmark.circle.fill").foregroundStyle(Color.leaf).font(.callout.bold())
                changeList(turn.details)
                if let undo=chat.undo,undo.associated==turn.id {
                    if undo.fieldUndo || store.state.revision==undo.revision {
                        Button(undo.label){chat.undoLast(store)}.disabled(chat.busy).buttonStyle(.link)
                    } else {
                        Text("后续进度已更新，无法撤销整批。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }.padding(12)
         .background(turn.user ? Color.tomato.opacity(0.085):Color.secondary.opacity(0.065),in:RoundedRectangle(cornerRadius:13))
         .padding(turn.user ? .leading:.trailing,turn.user ? 36:12)
         .frame(maxWidth:.infinity,alignment:turn.user ? .trailing:.leading)
    }
    private var composer:some View {
        VStack(alignment:.leading,spacing:10){
            if !chat.photos.isEmpty {
                HStack(spacing:10) {
                    ForEach(chat.photos){p in
                        if let image=NSImage(data:p.jpeg){
                            Image(nsImage:image).resizable().scaledToFill().frame(width:61,height:49)
                                .clipShape(RoundedRectangle(cornerRadius:7))
                                .overlay(alignment:.topTrailing){
                                    Button{chat.photos.removeAll{$0.id==p.id}}label:{
                                        Image(systemName:"xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white,.black)
                                    }.iconLabel("移除图片")
                                }
                        }
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    if chat.draft.isEmpty {
                        Text("发消息…").foregroundStyle(.tertiary).allowsHitTesting(false)
                    }
                    ComposerText(text: $chat.draft, chat: chat, submit: { chat.submit(store) })
                        .frame(height: 42).disabled(chat.busy)
                }.padding(.vertical, 4)
                if chat.busy {
                    control("stop.fill", "停止生成") { chat.cancel() }.disabled(chat.applying)
                } else {
                    Button { chat.submit(store) } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 28))
                            .foregroundStyle(chat.canSend ? Color.tomato : .secondary)
                            .frame(width: 32, height: 32).contentShape(Rectangle())
                    }.iconLabel("发送给 DeepSeek").disabled(!chat.canSend || !store.connected)
                }
            }
            .padding(10).padding(.leading, 4)
            .background(sidebar ? Color.paper : Color.secondary.opacity(0.06), in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).stroke(Color.rule).allowsHitTesting(false) }
        }.padding(12)
    }
    private func drop(_ providers:[NSItemProvider])->Bool {
        guard !chat.busy else{return false}
        for item in providers.prefix(4) {
            let file=item.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            let type=file ? UTType.fileURL.identifier:UTType.image.identifier
            item.loadDataRepresentation(forTypeIdentifier:type){data,_ in
                Task { @MainActor in
                    guard let data else {chat.error="无法载入这张图片。";return}
                    if file,let url=URL(dataRepresentation:data,relativeTo:nil) {chat.readPhoto(url)}
                    else {chat.addPhoto(data)}
                }
            }
        }
        return true
    }
}

struct KeyPane:View {
    @ObservedObject var chat:AssistantChat
    @AppStorage("assistantSidebar") private var sidebar = false
    @State private var secret=""
    @State private var remember=true
    @State private var issue:String?
    @State private var saved=false
    @State private var deleting=false
    @State private var stored=false

    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14){
                Picker("显示方式", selection: $sidebar) {
                    Text("悬浮窗").tag(false)
                    Text("右侧边栏").tag(true)
                }.pickerStyle(.segmented)
                Divider()
                HStack{
                    Label("DeepSeek",systemImage:"key.fill").font(.title3.bold())
                    Spacer()
                    Text(stored ? "钥匙串已保存":chat.isConfigured ? "本次已配置":"未配置")
                        .foregroundStyle(stored || chat.isConfigured ? Color.leaf:.secondary).font(.caption)
                }
                Text("文字和图片由 deepseek-flash 处理，费用由你的 DeepSeek 账户承担。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                SecureField("DeepSeek API Key",text:$secret)
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                    .onSubmit{save()}
                Toggle("保存在这台 Mac 的钥匙串中",isOn:$remember)
                Text(remember ? "退出后仍可使用，不通过 iCloud 同步。密钥不写入项目或备份。保存时不发送请求。" :
                        "新密钥仅在本次运行中使用，退出后失效。原有钥匙串记录不会被覆盖。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                HStack{
                    if stored || chat.isConfigured {
                        Button("移除密钥",role:.destructive){deleting=true}.disabled(chat.busy)
                    }
                    Spacer()
                    Button(remember ? "保存密钥":"本次使用"){save()}.buttonStyle(.borderedProminent)
                        .disabled(secret.isEmpty || chat.busy)
                }
                if let issue {Text(issue).font(.callout).foregroundStyle(saved ? Color.leaf:.red)}
                Divider()
                Text("发送消息时，DeepSeek 会收到最近对话和最近一批截图。查询时可读取计时、未归档任务和今天的日历事件标题与时间。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }.padding(20).frame(maxWidth:.infinity,alignment:.leading)
        }.onAppear{stored=KeyVault.hasSavedItem()}
         .onDisappear{secret=""}
         .alert("从本机和钥匙串移除密钥？",isPresented:$deleting){
            Button("取消",role:.cancel){}
            Button("移除",role:.destructive){
                do {try chat.removeKey();secret="";stored=false;saved=true;issue="已清除本机密钥。"}
                catch {saved=false;issue=error.localizedDescription}
            }
         }
    }
    private func save() {
        guard !secret.isEmpty,!chat.busy else{return}
        do {
            try chat.configure(key:secret,remember:remember)
            secret="";saved=true;stored=KeyVault.hasSavedItem()
            issue=remember ? "已保存。首次发送时验证密钥。":"已启用本次密钥。"
        }catch{saved=false;issue=error.localizedDescription}
    }
}

private final class ChatTextView:NSTextView {
    var insertImage:((NSPasteboard)->Bool)?
    var send:(()->Void)?
    override func paste(_ sender:Any?) {
        if insertImage?(.general) != true {super.pasteAsPlainText(sender)}
    }
    override func keyDown(with event:NSEvent) {
        if (event.keyCode==36 || event.keyCode==76) && !hasMarkedText() {
            if event.modifierFlags.contains(.shift) { insertNewline(nil) }
            else { send?() }
            return
        }
        super.keyDown(with:event)
    }
}

private struct ComposerText:NSViewRepresentable {
    @Binding var text:String
    var chat:AssistantChat
    let submit:()->Void
    class Delegate:NSObject,NSTextViewDelegate {
        var binding:Binding<String>
        var focused = false
        init(_ text:Binding<String>){binding=text}
        func textDidChange(_ n:Notification){
            if let view=n.object as? NSTextView {binding.wrappedValue=view.string}
        }
    }
    func makeCoordinator()->Delegate {Delegate($text)}
    func makeNSView(context:Context)->NSScrollView {
        let wrapper=NSScrollView()
        wrapper.drawsBackground=false;wrapper.hasVerticalScroller=true;wrapper.autohidesScrollers=true
        let view=ChatTextView(frame:.zero)
        view.autoresizingMask=[.width];view.drawsBackground=false
        view.isRichText=false;view.isVerticallyResizable=true;view.isHorizontallyResizable=false
        view.textContainer?.widthTracksTextView=true
        view.textContainer?.lineFragmentPadding=0
        view.font=NSFont.systemFont(ofSize:14);view.textColor = .labelColor
        view.isAutomaticQuoteSubstitutionEnabled=false
        view.delegate=context.coordinator;view.setAccessibilityLabel("给 AI 助手发消息")
        wrapper.documentView=view
        return wrapper
    }
    func updateNSView(_ wrapper:NSScrollView,context:Context){
        guard let view=wrapper.documentView as? ChatTextView else{return}
        view.isEditable=context.environment.isEnabled
        view.send=submit
        view.insertImage={ [weak chat] board in chat?.consumeImage(board) ?? false }
        if view.string != text && !view.hasMarkedText() {view.string=text}
        if !context.coordinator.focused {
            context.coordinator.focused=true
            DispatchQueue.main.async { [weak view] in
                if let view {view.window?.makeFirstResponder(view)}
            }
        }
    }
}
