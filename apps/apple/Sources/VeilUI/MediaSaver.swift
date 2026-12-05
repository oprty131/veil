import Foundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

enum MediaSaver {
    static func saveVideo(_ url: URL) {
        #if os(iOS)
        if url.isFileURL {
            UISaveVideoAtPathToSavedPhotosAlbum(url.path, nil, nil, nil)
            return
        }
        Task {
            guard let (temporary, _) = try? await URLSession.shared.download(from: url) else { return }
            let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("veil-\(UUID().uuidString).\(ext)")
            try? FileManager.default.moveItem(at: temporary, to: destination)
            await MainActor.run {
                UISaveVideoAtPathToSavedPhotosAlbum(destination.path, nil, nil, nil)
            }
        }
        #else
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent.isEmpty ? "veil-video.mp4" : url.lastPathComponent
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        if url.isFileURL {
            try? FileManager.default.copyItem(at: url, to: destination)
        } else {
            Task {
                guard let (temporary, _) = try? await URLSession.shared.download(from: url) else { return }
                try? FileManager.default.copyItem(at: temporary, to: destination)
            }
        }
        #endif
    }
}
