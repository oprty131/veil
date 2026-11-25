import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import VeilCore

struct ComposerView: View {
    @EnvironmentObject private var model: AppModel
    let conversation: Conversation
    @State private var photoItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(VeilTheme.border)
            HStack(alignment: .bottom, spacing: 9) {
                attachmentMenu
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Message \(conversation.displayTitle(me: model.me))", text: $model.draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(.body, design: .rounded))
                        .foregroundStyle(VeilTheme.text)
                        .lineLimit(1...6)
                        .focused($focused)
                        .onSubmit { send() }
                        .onChange(of: model.draft) { _, value in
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
                let kind = fileKind(url)
                Task { await model.sendAttachment(url, kind: kind) }
            case .failure(let error):
                model.errorMessage = error.localizedDescription
            }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { await importPhoto(item) }
        }
    }

    private var canSend: Bool {
        !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !model.isSending && !model.isUploading
    }

    private var attachmentMenu: some View {
        Menu {
            PhotosPicker(selection: $photoItem, matching: .any(of: [.images, .videos])) {
                Label("Photo or video", systemImage: "photo.on.rectangle")
            }
            Button { showFileImporter = true } label: {
                Label("File", systemImage: "doc")
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(VeilTheme.muted)
                .frame(width: 36, height: 36)
                .background(VeilTheme.elevated.opacity(0.8), in: Circle())
                .overlay(Circle().stroke(VeilTheme.border, lineWidth: 1))
        }
        .fixedSize()
        .veilHelp("Attach a photo, video or file")
    }

    private func send() {
        guard canSend else { return }
        Task { await model.sendDraft() }
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                model.errorMessage = "That photo could not be read."
                return
            }
            let type = item.supportedContentTypes.first
            let ext = type?.preferredFilenameExtension ?? "jpg"
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + "." + ext)
            try data.write(to: temp, options: .atomic)
            let kind = type?.conforms(to: .movie) == true ? "video" : "image"
            await model.sendAttachment(temp, kind: kind)
            try? FileManager.default.removeItem(at: temp)
            photoItem = nil
        } catch {
            model.errorMessage = error.localizedDescription
        }
    }

    private func fileKind(_ url: URL) -> String {
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .image) == true { return "image" }
        if type?.conforms(to: .movie) == true || type?.conforms(to: .video) == true { return "video" }
        if type?.conforms(to: .audio) == true { return "audio" }
        return "file"
    }
}
