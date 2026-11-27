import SwiftUI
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
}

struct ComposerView: View {
    @EnvironmentObject private var model: AppModel
    let conversation: Conversation
    @State private var photoItem: PhotosPickerItem?
    @State private var showAttachments = false
    @State private var showFileImporter = false
    @State private var pending: PendingAttachment?
    @State private var preview: PreviewImage?
    @StateObject private var voice = VoiceRecorder()
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(VeilTheme.border)
            if let pending {
                pendingRow(pending)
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
                        guard let url = voice.stop() else { return }
                        Task {
                            _ = await model.sendAttachment(url, kind: "audio")
                            try? FileManager.default.removeItem(at: url)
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
                        if model.isSending || model.isUploading {
                            ProgressView().controlSize(.small).tint(Color(hex: 0x0B0714))
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(Color(hex: 0x0B0714))
                        }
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
        .onChange(of: photoItem) { item in
            guard let item else { return }
            showAttachments = false
            Task { await importPhoto(item) }
        }
        .onDisappear {
            voice.cancel()
            if !model.isUploading && !model.isSending { discardPending() }
        }
    }

    private var placeholder: String {
        pending == nil ? "Message \(conversation.displayTitle(me: model.me))" : "Add a caption…"
    }

    private var canSend: Bool {
        (pending != nil || !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && !model.isUploading
    }

    @ViewBuilder
    private func pendingRow(_ item: PendingAttachment) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(VeilTheme.elevated)
                if let preview, item.kind == "image" {
                    #if os(macOS)
                    Image(nsImage: preview).resizable().scaledToFill()
                    #else
                    Image(uiImage: preview).resizable().scaledToFill()
                    #endif
                } else {
                    Image(systemName: item.kind == "video" ? "film" : "doc")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(VeilTheme.violet)
                }
            }
            .frame(width: 58, height: 58)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(item.kind == "image" ? "Photo" : item.kind == "video" ? "Video" : item.kind == "audio" ? "Voice message" : "File")
                    .font(.system(.caption, design: .rounded, weight: .medium))
                    .foregroundStyle(VeilTheme.text)
                    .lineLimit(1)
                Text("\(item.kind.capitalized) ready to send")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
            }
            Spacer(minLength: 4)
            Button { discardPending() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(VeilTheme.muted)
                    .frame(width: 28, height: 28)
                    .background(VeilTheme.elevated, in: Circle())
            }
            .buttonStyle(.plain)
            .help("Remove attachment")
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
            PhotosPicker(selection: $photoItem,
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
        if let pending {
            let caption = model.draft
            Task {
                if await model.sendAttachment(pending.url, kind: pending.kind, caption: caption) {
                    model.draft = ""
                    clearPending(removeFile: true)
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
            photoItem = nil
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
                    photoItem = nil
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
                    clearPending(removeFile: true)
                    pending = PendingAttachment(url: dest, kind: kind, name: name)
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
        if removeFile, let url = pending?.url {
            try? FileManager.default.removeItem(at: url)
        }
        pending = nil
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
