import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers
import VeilCore

#if os(iOS)
import UIKit
private typealias PlatformImage = UIImage
#else
private typealias PlatformImage = NSImage
#endif

/// Inline gallery that replaces the keyboard when the composer's "+" button is
/// tapped. It mirrors the Discord/TikTok attachment sheet: camera, photo
/// library and files on top, then a tappable grid of recent photos.
struct AttachmentPanel: View {
    @EnvironmentObject private var model: AppModel
    @Binding var pending: [PendingAttachment]
    @Binding var photoItems: [PhotosPickerItem]
    let onCamera: () -> Void
    let onFiles: () -> Void

    @State private var access: PHAuthorizationStatus = .notDetermined
    @State private var assets: [PHAsset] = []
    @State private var loading = true
    @State private var importing: Set<String> = []

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 22) {
                #if os(iOS)
                actionButton("Camera", icon: "camera.fill", action: onCamera)
                #endif
                PhotosPicker(
                    selection: $photoItems,
                    maxSelectionCount: 10,
                    matching: .any(of: [.images, .videos]),
                    preferredItemEncoding: .current
                ) {
                    actionLabel("Photos", icon: "photo.on.rectangle")
                }
                .buttonStyle(.plain)

                actionButton("Files", icon: "doc.fill", action: onFiles)

                Spacer(minLength: 0)
                if !pending.isEmpty {
                    Text("\(pending.count)/10")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                }
            }
            .padding(.horizontal, 18)

            recentSection
        }
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(VeilTheme.panel)
        .task { await load() }
    }

    @ViewBuilder
    private var recentSection: some View {
        switch access {
        case .denied, .restricted:
            permissionDenied
        case .notDetermined:
            progress
        default:
            if loading {
                progress
            } else if assets.isEmpty {
                Text("No recent photos")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
                    .frame(maxWidth: .infinity, minHeight: 150)
            } else {
                VStack(spacing: 5) {
                    HStack {
                        Text("Recent")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(VeilTheme.text)
                        Spacer()
                        Text("Photos")
                            .font(.system(size: 9, design: .rounded))
                            .foregroundStyle(VeilTheme.muted)
                    }
                    .padding(.horizontal, 18)

                    ScrollView {
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4),
                            spacing: 4
                        ) {
                            ForEach(assets, id: \.localIdentifier) { asset in
                                assetCell(asset)
                            }
                        }
                    }
                    .frame(height: 232)
                    .padding(.horizontal, 14)
                }
            }
        }
    }

    private var progress: some View {
        ProgressView()
            .tint(VeilTheme.violet)
            .frame(maxWidth: .infinity, minHeight: 150)
    }

    private var permissionDenied: some View {
        VStack(spacing: 8) {
            Text("Allow photo access to see recent images here.")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(VeilTheme.muted)
            #if os(iOS)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(VeilTheme.violet)
            #endif
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    private func assetCell(_ asset: PHAsset) -> some View {
        let selectedIndex = pending.firstIndex { $0.sourceId == asset.localIdentifier }
        Button {
            toggle(asset)
        } label: {
            ZStack(alignment: .topTrailing) {
                PhotoAssetThumbnail(asset: asset)
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay {
                        if selectedIndex != nil {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(VeilTheme.violet.opacity(0.22))
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(VeilTheme.violet, lineWidth: 2)
                        }
                    }
                if let selectedIndex {
                    Text("\(selectedIndex + 1)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(hex: 0x100A1C))
                        .frame(width: 18, height: 18)
                        .background(VeilTheme.violet, in: Circle())
                        .padding(3)
                }
                if importing.contains(asset.localIdentifier) {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(0.65)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black.opacity(0.28))
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func actionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { actionLabel(title, icon: icon) }
            .buttonStyle(.plain)
    }

    private func actionLabel(_ title: String, icon: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(VeilTheme.violet)
                .frame(width: 42, height: 42)
                .background(VeilTheme.elevated, in: Circle())
                .overlay(Circle().stroke(VeilTheme.border, lineWidth: 1))
            Text(title)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(VeilTheme.muted)
        }
    }

    private func load() async {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            status = await withCheckedContinuation { continuation in
                PHPhotoLibrary.requestAuthorization(for: .readWrite) { result in
                    continuation.resume(returning: result)
                }
            }
        }
        await MainActor.run { access = status }
        guard status == .authorized || status == .limited else {
            await MainActor.run { loading = false }
            return
        }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 60
        let result = PHAsset.fetchAssets(with: .image, options: options)
        var found: [PHAsset] = []
        found.reserveCapacity(min(result.count, 60))
        result.enumerateObjects { asset, _, _ in found.append(asset) }
        await MainActor.run {
            assets = found
            loading = false
        }
    }

    private func toggle(_ asset: PHAsset) {
        if let index = pending.firstIndex(where: { $0.sourceId == asset.localIdentifier }) {
            let removed = pending.remove(at: index)
            try? FileManager.default.removeItem(at: removed.url)
            return
        }
        guard pending.count < 10 else {
            model.errorMessage = "You can attach up to 10 files per message."
            return
        }
        guard !importing.contains(asset.localIdentifier) else { return }
        importing.insert(asset.localIdentifier)
        Task {
            let item = await Self.export(asset)
            await MainActor.run {
                importing.remove(asset.localIdentifier)
                if let item {
                    pending.append(item)
                } else {
                    model.errorMessage = "That photo could not be read. Try another one."
                }
            }
        }
    }

    private static func export(_ asset: PHAsset) async -> PendingAttachment? {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.version = .current
        let state = ResumeState()
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, uti, _, info in
                if (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
                guard state.claim() else { return }
                guard let data, !data.isEmpty else {
                    continuation.resume(returning: nil)
                    return
                }
                let ext = (uti.flatMap { UTType($0)?.preferredFilenameExtension }) ?? "jpg"
                let name = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? "photo.\(ext)"
                let dest = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(UUID().uuidString)-\(name)")
                do {
                    try data.write(to: dest, options: .atomic)
                    continuation.resume(
                        returning: PendingAttachment(
                            url: dest,
                            kind: "image",
                            name: name,
                            size: Int64(data.count),
                            sourceId: asset.localIdentifier
                        )
                    )
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

/// Guards a Photos callback that can fire more than once for one request.
private final class ResumeState {
    private let lock = NSLock()
    private var finished = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if finished { return false }
        finished = true
        return true
    }
}

private struct PhotoAssetThumbnail: View {
    let asset: PHAsset
    @State private var image: PlatformImage?

    private static let manager = PHCachingImageManager()

    var body: some View {
        ZStack {
            Rectangle().fill(VeilTheme.elevated)
            if let image {
                #if os(macOS)
                Image(nsImage: image).resizable().scaledToFill()
                #else
                Image(uiImage: image).resizable().scaledToFill()
                #endif
            } else {
                ProgressView()
                    .tint(VeilTheme.muted)
                    .scaleEffect(0.6)
            }
        }
        .clipped()
        .onAppear(perform: request)
    }

    private func request() {
        guard image == nil else { return }
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        let size = CGSize(width: 300, height: 300)
        Self.manager.requestImage(
            for: asset,
            targetSize: size,
            contentMode: .aspectFill,
            options: options
        ) { result, _ in
            guard let result else { return }
            DispatchQueue.main.async { image = result }
        }
    }
}
