import SwiftUI
import AVFoundation
import CoreTransferable
import PhotosUI
import UniformTypeIdentifiers
import VeilCore

#if os(macOS)
private typealias PreviewImage = NSImage
#else
private typealias PreviewImage = UIImage
#endif


/// PhotosPicker can hand back a file instead of loading the whole movie into
/// memory. Large videos previously went through `Data` and could exhaust the
/// app or fail before the upload started.
private struct PickedFile: Transferable {
    let url: URL
    let kind: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { value in
            SentTransferredFile(value.url)
        } importing: { received in
            try copy(received.file, kind: "video")
        }
        FileRepresentation(contentType: .image) { value in
            SentTransferredFile(value.url)
        } importing: { received in
            try copy(received.file, kind: "image")
        }
    }

    private static func copy(_ source: URL, kind: String) throws -> PickedFile {
        let ext = source.pathExtension.isEmpty ? (kind == "video" ? "mov" : "jpg") : source.pathExtension
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + "." + ext)
        // Transferable hands us a temporary file. Moving avoids a second full
        // copy for multi-hundred-megabyte videos; copy only if the provider
        // cannot move across volumes.
        do {
            try FileManager.default.moveItem(at: source, to: dest)
        } catch {
            try FileManager.default.copyItem(at: source, to: dest)
        }
        return PickedFile(url: dest, kind: kind)
    }
}

private struct PendingAttachment: Identifiable {
    let id = UUID()
    let url: URL
    let kind: String
    let name: String
    let size: Int64?
}

struct ComposerView: View {
    @EnvironmentObject private var model: AppModel
    let conversation: Conversation
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showAttachments = false
    @State private var showFileImporter = false
    @State private var showCamera = false
    @State private var pending: [PendingAttachment] = []
    @State private var preview: PreviewImage?
    @StateObject private var voice = VoiceRecorder()
    @State private var voicePreview: URL?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(VeilTheme.border)
            if let reply = model.replyingTo {
                composerBanner(
                    title: "Replying to " + (reply.senderId == model.me ? "yourself" : (conversation.members.first { $0.id == reply.senderId }?.displayName ?? "message")),
                    snippet: replySnippet(reply),
                    attachment: replyAttachment(reply),
                    onOpen: { model.jumpRequest = reply.id }
                ) { model.cancelReply() }
                .padding(.horizontal, 16)
                .padding(.top, 10)
            }
            if let edit = model.editing {
                composerBanner(title: "Editing message", snippet: edit.body.text ?? "") { model.cancelEdit() }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }
            if !pending.isEmpty {
                pendingRow
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }
            if showAttachments {
                attachmentTray
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            HStack(alignment: .bottom, spacing: 9) {
                Button {
                    if voice.isRecording {
                        if let url = voice.stop() {
                            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
                            pending.append(PendingAttachment(url: url, kind: "audio", name: "Voice message", size: size))
                            focused = true
                        }
                    } else {
                        Task {
                            if await voice.requestPermission(), voice.start() { focused = false }
                        }
                    }
                } label: {
                    Image(systemName: voice.isRecording ? "stop.circle.fill" : "mic")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(voice.isRecording ? VeilTheme.danger : VeilTheme.muted)
                        .frame(width: 36, height: 36)
                        .background(VeilTheme.elevated.opacity(0.8), in: Circle())
                        .overlay(Circle().stroke(VeilTheme.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(voice.isRecording ? "Send voice message" : "Record voice message")

                attachmentButton
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(placeholder, text: $model.draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(.body, design: .rounded))
                        .foregroundStyle(VeilTheme.text)
                        .lineLimit(1...6)
                        .focused($focused)
                        .onSubmit { send() }
                        .onChange(of: model.draft) { value in
                            if !value.isEmpty { model.notifyTyping() }
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 11)
                }
                .background(VeilTheme.elevated.opacity(0.8), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(VeilTheme.border, lineWidth: 1))

                Button(action: send) {
                    ZStack {
                        Circle()
                            .fill(LinearGradient(colors: [Color(hex: 0xC4B5FD), VeilTheme.violet],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 38, height: 38)
                        Image(systemName: model.editing != nil ? "checkmark" : "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color(hex: 0x0B0714))
                    }
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .opacity(canSend ? 1 : 0.45)
                .keyboardShortcut(.return, modifiers: [])
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            // A live `.ultraThinMaterial` here sits on top of the scrolling
            // chat and makes iOS re-blur the moving backdrop every frame. That
            // was one of the biggest scroll-costs on media-heavy threads; use an
            // opaque panel instead.
            .background(
                LinearGradient(
                    colors: [VeilTheme.panel.opacity(0.97), VeilTheme.background.opacity(0.97)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                handleCameraImage(image)
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showFileImporter) {
            DocumentPicker { urls in
                showFileImporter = false
                showAttachments = false
                for url in urls { stageFile(url, kind: fileKind(url)) }
            } onCancel: {
                showFileImporter = false
            }
            .ignoresSafeArea()
        }
        #else
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                showAttachments = false
                for url in urls { stageFile(url, kind: fileKind(url)) }
            case .failure(let error):
                model.errorMessage = error.localizedDescription
            }
        }
        #endif
        .onChange(of: photoItems) { items in
            guard !items.isEmpty else { return }
            showAttachments = false
            let selected = items
            photoItems = []
            Task {
                for item in selected { await importPhoto(item) }
            }
        }
        .onDisappear {
            voice.cancel()
            if let voicePreview { try? FileManager.default.removeItem(at: voicePreview) }
            self.voicePreview = nil
            if !model.isUploading && !model.isSending { discardPending() }
        }
    }

    private var placeholder: String {
        if model.editing != nil { return "Edit message" }
        if !pending.isEmpty { return "Add a caption…" }
        if model.replyingTo != nil { return "Reply" }
        return "Message \(conversation.displayTitle(me: model.me))"
    }

    private var canSend: Bool {
        !pending.isEmpty || !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var pendingRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pending) { item in
                    ZStack(alignment: .topTrailing) {
                        if item.kind == "audio" {
                            PendingVoiceChip(url: item.url)
                        } else if item.kind == "image", let image = makePreview(item.url) {
                            ZStack {
                                #if os(macOS)
                                Image(nsImage: image).resizable().scaledToFill()
                                #else
                                Image(uiImage: image).resizable().scaledToFill()
                                #endif
                            }
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        } else {
                            HStack(spacing: 8) {
                                Image(systemName: item.kind == "video" ? "film" : "doc")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(VeilTheme.violet)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.system(size: 10, weight: .medium, design: .rounded))
                                        .foregroundStyle(VeilTheme.text)
                                        .lineLimit(1)
                                    Text(item.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? item.kind.capitalized)
                                        .font(.system(size: 9, design: .rounded))
                                        .foregroundStyle(VeilTheme.muted)
                                }
                            }
                            .padding(.horizontal, 9)
                            .frame(width: 190, height: 64)
                            .background(VeilTheme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        Button {
                            try? FileManager.default.removeItem(at: item.url)
                            pending.removeAll { $0.id == item.id }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color.white)
                                .frame(width: 20, height: 20)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .offset(x: 4, y: -4)
                    }
                }
            }
        }
    }

    private var attachmentButton: some View {
        Button {
            focused = false
            withAnimation(.easeInOut(duration: 0.16)) { showAttachments.toggle() }
        } label: {
            Image(systemName: showAttachments ? "xmark" : "plus")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(VeilTheme.muted)
                .frame(width: 36, height: 36)
                .background(VeilTheme.elevated.opacity(0.8), in: Circle())
                .overlay(Circle().stroke(VeilTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .veilHelp("Attach a photo, video or file")
    }

    // A PhotosPicker placed directly in the hierarchy is reliable on iOS 16/17.
    // The old version opened a Menu first, and presenting the system picker from
    // a dismissing menu silently failed on some devices.
    private var attachmentTray: some View {
        HStack(spacing: 22) {
            #if os(iOS)
            trayButton("Camera", icon: "camera.fill") {
                showAttachments = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { showCamera = true }
            }
            #endif
            PhotosPicker(selection: $photoItems,
                         maxSelectionCount: 10,
                         matching: .any(of: [.images, .videos]),
                         preferredItemEncoding: .current) {
                trayButtonLabel("Photos", icon: "photo.on.rectangle")
            }
            .buttonStyle(.plain)
            trayButton("Files", icon: "doc.fill") {
                // Present after the tray settles; presenting while the tray is
                // being dismissed is what swallowed the picker on iOS.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                    showFileImporter = true
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(VeilTheme.panel.opacity(0.98))
    }

    private func trayButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { trayButtonLabel(title, icon: icon) }
            .buttonStyle(.plain)
    }

    private func trayButtonLabel(_ title: String, icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color(hex: 0x0B0714))
                .frame(width: 52, height: 52)
                .background(
                    LinearGradient(colors: [Color(hex: 0xC4B5FD), VeilTheme.violet],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: Circle()
                )
            Text(title)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(VeilTheme.text)
        }
    }

    private func send() {
        guard canSend else { return }
        if model.editing != nil {
            let text = model.draft
            showAttachments = false
            Task { await model.submitEdit(text) }
            return
        }
        showAttachments = false
        if !pending.isEmpty {
            let outgoing = pending.map {
                AppModel.OutgoingAttachment(url: $0.url, kind: $0.kind, filename: $0.name, size: $0.size.map(Int.init))
            }
            model.sendAttachments(outgoing, caption: model.draft, replyTo: model.replyingTo)
            // The core owns these files now (it deletes them when the upload
            // finishes or is cancelled), so only drop the references here.
            pending.removeAll()
            preview = nil
            model.draft = ""
        } else {
            Task { await model.sendDraft() }
        }
    }

    private func snippet(_ message: Message) -> String {
        if let text = message.body.text, !text.isEmpty { return text }
        if let caption = message.body.caption, !caption.isEmpty { return caption }
        if message.attachments.contains(where: { $0.isAudio }) { return "Voice message" }
        if message.attachments.contains(where: { $0.isVideo }) { return "Video" }
        if message.attachments.contains(where: { $0.isImage }) { return "Photo" }
        return message.attachments.first?.filename ?? "Message"
    }

    private func replyAttachment(_ message: Message) -> Attachment? {
        if let id = model.replyingAttachmentId {
            return message.attachments.first { $0.id == id && ($0.isImage || $0.isVideo) }
        }
        // Message-level reply to a media message: preview its first photo/clip.
        return message.attachments.first { $0.isImage || $0.isVideo }
    }

    private func replySnippet(_ message: Message) -> String {
        if let id = model.replyingAttachmentId,
           let attachment = message.attachments.first(where: { $0.id == id }) {
            if attachment.isImage { return "Photo" }
            if attachment.isVideo { return "Video" }
            return attachment.filename
        }
        return snippet(message)
    }

    private func composerBanner(title: String, snippet: String, attachment: Attachment? = nil,
                                onOpen: (() -> Void)? = nil,
                                onCancel: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(VeilTheme.violet)
                .frame(width: 2, height: 28)
            if let attachment {
                AttachmentThumbnail(attachment: attachment, size: 30)
                    .contentShape(Rectangle())
                    .onTapGesture { onOpen?() }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(VeilTheme.violet)
                    .lineLimit(1)
                Text(snippet)
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
            .onTapGesture { onOpen?() }
            Spacer(minLength: 6)
            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(VeilTheme.muted)
                    .frame(width: 22, height: 22)
                    .background(VeilTheme.elevated, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(VeilTheme.elevated.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let picked = try await item.loadTransferable(type: PickedFile.self) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            // Photos are downscaled to 1600 px and re-encoded by the shared
            // uploader; videos and documents keep their original bytes.
            stageFile(picked.url, kind: picked.kind, owned: true)
        } catch {
            // Some iCloud photos have no file representation until they are
            // materialized. Images are small enough to fall back to Data;
            // videos deliberately never take this path because they can be GBs.
            if item.supportedContentTypes.contains(where: { $0.conforms(to: .image) }),
               let data = try? await item.loadTransferable(type: Data.self),
               !data.isEmpty {
                let ext = item.supportedContentTypes.first(where: { $0.conforms(to: .image) })?.preferredFilenameExtension ?? "jpg"
                let temp = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString + "." + ext)
                do {
                    try data.write(to: temp, options: .atomic)
                    stageFile(temp, kind: "image", owned: true)
                            return
                } catch { /* fall through to the readable error below */ }
            }
            model.errorMessage = "That photo or video could not be read. Try picking it again."
        }
    }

    /// Copies a picked file into app-owned temp storage immediately, but does not
    /// upload it. The composer keeps it staged until the user taps Send.
    #if os(iOS)
    private func handleCameraImage(_ image: UIImage) {
        guard let data = image.jpegData(compressionQuality: 1.0) else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("camera-\(UUID().uuidString).jpg")
        do {
            try data.write(to: url, options: .atomic)
            stageFile(url, kind: "image", owned: true)
        } catch {
            model.errorMessage = error.localizedDescription
        }
    }
    #endif

    private func stageFile(_ source: URL, kind: String, owned: Bool = false) {
        let name = source.lastPathComponent.isEmpty ? "attachment" : source.lastPathComponent
        Task {
            let accessed = owned ? false : source.startAccessingSecurityScopedResource()
            defer { if accessed { source.stopAccessingSecurityScopedResource() } }
            do {
                let dest = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString + "-" + name)
                if owned {
                    try FileManager.default.moveItem(at: source, to: dest)
                } else {
                    do {
                        try FileManager.default.copyItem(at: source, to: dest)
                    } catch {
                        // Some Files providers refuse a straight copy but will
                        // still hand over the bytes. This is the difference
                        // between "picked a PDF" and "nothing happened".
                        let data = try Data(contentsOf: source, options: .mappedIfSafe)
                        try data.write(to: dest, options: .atomic)
                    }
                }
                await MainActor.run {
                    guard pending.count < 10 else {
                        model.errorMessage = "You can attach up to 10 files per message."
                        try? FileManager.default.removeItem(at: dest)
                        return
                    }
                    let attributes = try? FileManager.default.attributesOfItem(atPath: dest.path)
                    let size = (attributes?[.size] as? NSNumber)?.int64Value
                    pending.append(PendingAttachment(url: dest, kind: kind, name: name, size: size))
                    preview = makePreview(dest)
                    focused = true
                }
            } catch {
                await MainActor.run { model.errorMessage = error.localizedDescription }
                if owned { try? FileManager.default.removeItem(at: source) }
            }
        }
    }

    private func makePreview(_ url: URL) -> PreviewImage? {
        #if os(macOS)
        return NSImage(contentsOf: url)
        #else
        return UIImage(contentsOfFile: url.path)
        #endif
    }

    private func discardPending() {
        clearPending(removeFile: true)
    }

    private func clearPending(removeFile: Bool) {
        if removeFile {
            for item in pending { try? FileManager.default.removeItem(at: item.url) }
        }
        pending.removeAll()
        preview = nil
    }

    private func fileKind(_ url: URL) -> String {
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .image) == true { return "image" }
        if type?.conforms(to: .movie) == true || type?.conforms(to: .video) == true { return "video" }
        if type?.conforms(to: .audio) == true { return "audio" }
        return "file"
    }
}

private struct VoicePreviewRow: View {
    let url: URL
    let onSend: () -> Void
    let onCancel: () -> Void

    @State private var player: AVAudioPlayer?
    @State private var playing = false
    @State private var position = 0.0
    @State private var duration = 1.0
    @State private var dragging = false
    private let timer = Timer.publish(every: 0.15, on: .main, in: .common).autoconnect()
    private var bars: [CGFloat] { VoiceBars.heights(seed: url.lastPathComponent) }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: toggle) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color(hex: 0x0B0714))
                    .frame(width: 36, height: 36)
                    .background(VeilTheme.violet, in: Circle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                VoiceWaveform(bars: bars, progress: min(max(position / max(duration, 0.1), 0), 1)) { fraction in
                    prepare()
                    position = fraction * duration
                    player?.currentTime = position
                }
                .frame(height: 24)
                Text("Voice message · \(VeilFormat.duration(milliseconds: Int(position * 1000))) / \(VeilFormat.duration(milliseconds: Int(duration * 1000)))")
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
            }

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(VeilTheme.muted)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            Button(action: onSend) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color(hex: 0x0B0714))
                    .frame(width: 32, height: 32)
                    .background(VeilTheme.violet, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(VeilTheme.violet.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onAppear(perform: prepare)
        .onReceive(timer) { _ in
            guard let player, !dragging else { return }
            position = player.currentTime
            if playing && !player.isPlaying { playing = false }
        }
        .onDisappear { player?.stop() }
    }

    private func prepare() {
        guard player == nil else { return }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.prepareToPlay()
        duration = max(player?.duration ?? 1, 0.1)
    }

    private func toggle() {
        prepare()
        if playing {
            player?.pause()
            playing = false
        } else {
            player?.play()
            playing = true
        }
    }
}

private struct PendingVoiceChip: View {
    let url: URL
    @State private var player: AVAudioPlayer?
    @State private var playing = false
    @State private var position = 0.0
    @State private var duration = 0.0
    private let timer = Timer.publish(every: 0.15, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color(hex: 0x0B0714))
                    .frame(width: 32, height: 32)
                    .background(VeilTheme.violet, in: Circle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                VoiceWaveform(bars: VoiceBars.heights(seed: url.lastPathComponent),
                              progress: duration > 0 ? position / duration : 0) { fraction in
                    guard duration > 0 else { return }
                    position = fraction * duration
                    player?.currentTime = position
                }
                .frame(height: 22)
                HStack(spacing: 0) {
                    Text(VeilFormat.duration(milliseconds: Int(position * 1000)))
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(VeilTheme.text.opacity(0.9))
                    Spacer(minLength: 6)
                    Text(VeilFormat.duration(milliseconds: Int(duration * 1000)))
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                }
            }
        }
        .padding(.horizontal, 9)
        .frame(width: 210, height: 64, alignment: .leading)
        .background(VeilTheme.violet.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .task(id: url) {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.prepareToPlay()
            if let value = player?.duration, value > 0 {
                duration = value
            } else if let assetDuration = try? await AVURLAsset(url: url).load(.duration) {
                let seconds = CMTimeGetSeconds(assetDuration)
                if seconds.isFinite { duration = seconds }
            }
        }
        .onReceive(timer) { _ in
            guard let player, playing else { return }
            position = player.currentTime
            if !player.isPlaying { playing = false }
        }
    }

    private func toggle() {
        if playing {
            player?.pause()
            playing = false
        } else {
            player?.play()
            playing = true
        }
    }
}
