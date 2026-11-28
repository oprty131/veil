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
    @State private var pending: [PendingAttachment] = []
    @State private var preview: PreviewImage?
    @StateObject private var voice = VoiceRecorder()
    @State private var voicePreview: URL?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(VeilTheme.border)
            if let voicePreview {
                VoicePreviewRow(url: voicePreview, onSend: {
                    Task {
                        _ = await model.sendAttachment(voicePreview, kind: "audio")
                        try? FileManager.default.removeItem(at: voicePreview)
                        self.voicePreview = nil
                    }
                }, onCancel: {
                    try? FileManager.default.removeItem(at: voicePreview)
                    self.voicePreview = nil
                })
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
                        voicePreview = voice.stop()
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
                        Image(systemName: "arrow.up")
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
            .background(.ultraThinMaterial.opacity(0.65))
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url):
                showAttachments = false
                stageFile(url, kind: fileKind(url))
            case .failure(let error):
                model.errorMessage = error.localizedDescription
            }
        }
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
        pending.isEmpty ? "Message \(conversation.displayTitle(me: model.me))" : "Add a caption…"
    }

    private var canSend: Bool {
        (!pending.isEmpty || !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && !model.isUploading
    }

    private var pendingRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pending) { item in
                    ZStack(alignment: .topTrailing) {
                        if item.kind == "image", let image = makePreview(item.url) {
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
                                        .font(.system(size: 10, design: .rounded, weight: .medium))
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
        HStack(spacing: 8) {
            PhotosPicker(selection: $photoItems,
                         maxSelectionCount: 10,
                         matching: .any(of: [.images, .videos]),
                         preferredItemEncoding: .current) {
                trayLabel("Photo or video", icon: "photo.on.rectangle")
            }
            Button {
                showAttachments = false
                showFileImporter = true
            } label: {
                trayLabel("File", icon: "doc")
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
    }

    private func trayLabel(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(.caption, design: .rounded, weight: .medium))
            .foregroundStyle(VeilTheme.text)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(VeilTheme.elevated, in: Capsule())
            .overlay(Capsule().stroke(VeilTheme.border, lineWidth: 1))
    }

    private func send() {
        guard canSend else { return }
        showAttachments = false
        if !pending.isEmpty {
            let items = pending
            let caption = model.draft
            let outgoing = items.map {
                AppModel.OutgoingAttachment(url: $0.url, kind: $0.kind, filename: $0.name)
            }
            Task {
                if await model.sendAttachments(outgoing, caption: caption) {
                    pending.removeAll()
                    model.draft = ""
                }
            }
        } else {
            Task { await model.sendDraft() }
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let picked = try await item.loadTransferable(type: PickedFile.self) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            // Send the original bytes. Do not transcode or re-compress here.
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
                    try FileManager.default.copyItem(at: source, to: dest)
                }
                await MainActor.run {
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
    private let timer = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 9) {
            Button {
                if player == nil {
                    player = try? AVAudioPlayer(contentsOf: url)
                    player?.prepareToPlay()
                    duration = max(player?.duration ?? 1, 0.1)
                }
                if playing { player?.pause() } else { player?.play() }
                playing.toggle()
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(VeilTheme.violet)
                    .frame(width: 32, height: 32)
                    .background(VeilTheme.violet.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)

            Slider(value: $position, in: 0...max(duration, 0.1)) { editing in
                if !editing {
                    player?.currentTime = position
                    if playing { player?.play() }
                }
            }
            .tint(VeilTheme.violet)

            Text(String(format: "%d:%02d", Int(position) / 60, Int(position) % 60))
                .font(.system(size: 9, design: .rounded))
                .foregroundStyle(VeilTheme.muted)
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
        .padding(.vertical, 7)
        .background(VeilTheme.elevated.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.prepareToPlay()
            duration = max(player?.duration ?? 1, 0.1)
        }
        .onReceive(timer) { _ in
            if let player { position = player.currentTime }
        }
        .onDisappear { player?.stop() }
    }
}
