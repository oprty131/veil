import SwiftUI
import AVKit
import AVFoundation
#if os(iOS)
import UIKit
import WebKit
#else
import AppKit
import WebKit
#endif

#if os(macOS)
private typealias PlatformViewRepresentable = NSViewRepresentable
#else
private typealias PlatformViewRepresentable = UIViewRepresentable
#endif

/// AVPlayer refuses WebM, so those clips get a small WKWebView player that
/// keeps the same dark custom-control feel. MP4/MOV use AVPlayerLayer with
/// controls we own instead of AVKit's system player.
#if os(macOS)
private typealias VideoPoster = NSImage
#else
private typealias VideoPoster = UIImage
#endif

struct VeilVideoPlayer: View {
    let url: URL
    let mime: String
    var remoteURL: URL? = nil
    var size: CGSize = CGSize(width: 320, height: 180)

    @StateObject private var engine = VeilPlayerEngine()
    @State private var expanded = false
    @State private var poster: VideoPoster?
    @State private var controlsVisible = true
    @State private var hideControlsTask: Task<Void, Never>?

    private var isWebM: Bool {
        mime.lowercased().contains("webm") || url.pathExtension.lowercased() == "webm"
    }

    var body: some View {
        Button { expanded = true } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(VeilTheme.elevated.opacity(0.35))
                if let poster {
                    #if os(macOS)
                    Image(nsImage: poster).resizable().scaledToFill()
                    #else
                    Image(uiImage: poster).resizable().scaledToFill()
                    #endif
                }
                Image(systemName: "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.52), in: Circle())
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .task(id: url) {
            guard !isWebM, poster == nil else { return }
            if let cached = VideoPosterCache.cached(url) {
                poster = Self.platformImage(cached)
                return
            }
            if let generated = await VideoPosterCache.load(url) {
                poster = Self.platformImage(generated)
            }
        }
        .veilPlayerCover(isPresented: $expanded) {
            ZStack {
                Color.black.ignoresSafeArea()
                VideoPlayerBody(engine: engine, url: url, isWebM: isWebM,
                                expanded: true, controlsVisible: $controlsVisible,
                                onExpand: { expanded = false },
                                onInteraction: scheduleControlsHide)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onAppear {
                        if !isWebM { engine.load(url) }
                        engine.toggle()
                        controlsVisible = true
                        scheduleControlsHide()
                    }
                if controlsVisible {
                    VStack {
                        HStack(spacing: 10) {
                            Button { expanded = false } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 38, height: 38)
                                    .background(.black.opacity(0.5), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Close video")
                            Spacer()
                            Button {
                                MediaSaver.saveVideo(remoteURL ?? url)
                            } label: {
                                Image(systemName: "arrow.down.to.line")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 38, height: 38)
                                    .background(.black.opacity(0.5), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Save video")
                            ShareSheetButton(items: [url]) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 38, height: 38)
                                    .background(.black.opacity(0.5), in: Circle())
                            }
                            if let remoteURL {
                                Button {
                                    PlatformLink.open(remoteURL)
                                } label: {
                                    Image(systemName: "safari")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 38, height: 38)
                                        .background(.black.opacity(0.5), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Open video in browser")
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 14)
                        Spacer()
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.18), value: controlsVisible)
            .preferredColorScheme(.dark)
        }
        .onChange(of: engine.playing) { playing in
            // Pausing keeps the controls up. While playing, a tap or three
            // idle seconds hides the top bar, seek slider and buttons.
            withAnimation(.easeInOut(duration: 0.18)) { controlsVisible = true }
            if playing { scheduleControlsHide() }
        }
        .onChange(of: expanded) { isExpanded in
            if !isExpanded {
                hideControlsTask?.cancel()
                engine.pause()
            }
        }
        .onDisappear {
            hideControlsTask?.cancel()
            engine.pause()
        }
    }

    private func scheduleControlsHide() {
        hideControlsTask?.cancel()
        guard engine.playing else { return }
        hideControlsTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.18)) { controlsVisible = false }
            }
        }
    }

    private static func platformImage(_ image: CGImage) -> VideoPoster {
        #if os(macOS)
        return NSImage(cgImage: image, size: .zero)
        #else
        return UIImage(cgImage: image)
        #endif
    }
}

private struct VideoPlayerBody: View {
    @ObservedObject var engine: VeilPlayerEngine
    let url: URL
    let isWebM: Bool
    let expanded: Bool
    @Binding var controlsVisible: Bool
    let onExpand: () -> Void
    let onInteraction: () -> Void

    @State private var scrub = 0.0
    @State private var scrubbing = false

    private let timer = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.clear
            if isWebM {
                WebVideoSurface(url: url)
            } else {
                PlayerLayerView(player: engine.player)
                // The whole video surface toggles the custom controls. It sits
                // below the controls so buttons and the scrubber still win taps.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { toggleControls() }
            }

            if !isWebM {
                if !engine.ready {
                    ProgressView().tint(.white)
                }

                if controlsVisible {
                    VStack(spacing: 0) {
                        HStack {
                            if engine.failed {
                                Button {
                                    engine.retry()
                                    onInteraction()
                                } label: {
                                    Label("Retry video", systemImage: "arrow.clockwise")
                                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(.black.opacity(0.4), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                            Button {
                                onExpand()
                                onInteraction()
                            } label: {
                                Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 30, height: 30)
                                    .background(.black.opacity(0.35), in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(10)

                        Spacer()
                        Button {
                            engine.toggle()
                            onInteraction()
                        } label: {
                            Image(systemName: engine.playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 21, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 54, height: 54)
                                .background(.black.opacity(0.38), in: Circle())
                                .overlay(Circle().stroke(.white.opacity(0.25), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .opacity(engine.ready ? 1 : 0)

                        Spacer()

                        VStack(spacing: 4) {
                            Slider(value: $scrub,
                                   in: 0...max(engine.duration, 0.01),
                                   onEditingChanged: { editing in
                                       scrubbing = editing
                                       onInteraction()
                                       if !editing { engine.seek(scrub) }
                                   })
                                .tint(VeilTheme.violet)
                            HStack(spacing: 8) {
                                Text(time(scrubbing ? scrub : engine.current))
                                Text("/")
                                Text(time(engine.duration))
                                Spacer()
                                Button {
                                    engine.setMuted(!engine.muted)
                                    onInteraction()
                                } label: {
                                    Image(systemName: engine.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.9))
                                }
                                .buttonStyle(.plain)
                            }
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.82))
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 9)
                    }
                    .transition(.opacity)
                }
            }

            if isWebM && controlsVisible {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            onExpand()
                            onInteraction()
                        } label: {
                            Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(.black.opacity(0.4), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(10)
                .transition(.opacity)
            }
        }
        .aspectRatio(isWebM ? 16.0 / 9.0 : engine.aspectRatio, contentMode: .fit)
        .animation(.easeInOut(duration: 0.18), value: controlsVisible)
        .onReceive(timer) { _ in
            if !isWebM { engine.tick() }
            if !scrubbing { scrub = engine.current }
        }
        .onChange(of: engine.current) { value in
            if !scrubbing { scrub = value }
        }
    }

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.18)) { controlsVisible.toggle() }
        if controlsVisible { onInteraction() }
    }

    private func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}

private struct PlayerLayerView: PlatformViewRepresentable {
    let player: AVPlayer

    #if os(iOS)
    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerUIView, context: Context) {
        view.playerLayer.player = player
    }

    final class PlayerUIView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    #else
    func makeNSView(context: Context) -> PlayerNSView {
        let view = PlayerNSView()
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ view: PlayerNSView, context: Context) {
        view.playerLayer.player = player
    }

    final class PlayerNSView: NSView {
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer = AVPlayerLayer()
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    #endif
}

private let veilPauseWebVideos = Notification.Name("VeilPauseWebVideos")

@MainActor
final class VideoPlaybackCenter {
    static let shared = VideoPlaybackCenter()
    private weak var active: VeilPlayerEngine?
    private init() {}
    func activate(_ engine: VeilPlayerEngine) {
        if active !== engine { active?.pause() }
        active = engine
        NotificationCenter.default.post(name: veilPauseWebVideos, object: nil)
    }
    func pause() {
        active?.pause()
        NotificationCenter.default.post(name: veilPauseWebVideos, object: nil)
    }
}

final class VeilPlayerEngine: ObservableObject {
    let player = AVPlayer()
    @Published var ready = false
    @Published var playing = false
    @Published var duration = 0.0
    @Published var current = 0.0
    @Published var muted = false
    @Published var failed = false
    @Published var aspectRatio: CGFloat = 16.0 / 9.0

    private var loadedURL: URL?
    private var source: URL?
    private var endObserver: NSObjectProtocol?

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    func load(_ url: URL) {
        guard loadedURL != url else { return }
        loadedURL = url
        source = url
        failed = false
        ready = false
        configureAudioSession()
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        player.isMuted = muted
        if let track = item.asset.tracks(withMediaType: .video).first {
            let transformed = track.naturalSize.applying(track.preferredTransform)
            let width = abs(transformed.width)
            let height = abs(transformed.height)
            if width > 0, height > 0 { aspectRatio = width / height }
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.playing = false
                self?.current = self?.duration ?? 0
            }
        }
    }

    func tick() {
        guard let item = player.currentItem else { return }
        let seconds = item.duration.seconds
        if seconds.isFinite, seconds > 0, abs(duration - seconds) > 0.05 {
            duration = seconds
        }
        let now = player.currentTime().seconds
        if now.isFinite, now >= 0 { current = min(now, max(duration, now)) }
        playing = player.timeControlStatus == .playing
        if item.status == .readyToPlay { ready = true }
        if item.status == .failed { failed = true; playing = false }
    }

    @MainActor func toggle() {
        if player.timeControlStatus == .playing {
            player.pause(); playing = false
        } else {
            if duration > 0, current >= duration - 0.1 { seek(0) }
            VideoPlaybackCenter.shared.activate(self)
            player.play(); playing = true
        }
    }

    func pause() { player.pause(); playing = false }

    func retry() {
        guard let source else { return }
        player.pause()
        playing = false
        loadedURL = nil
        load(source)
    }

    func seek(_ seconds: Double) {
        let clamped = max(0, min(seconds, max(duration, seconds)))
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        current = clamped
    }

    func setMuted(_ value: Bool) { muted = value; player.isMuted = value }

    private func configureAudioSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
        #endif
    }
}

private struct WebVideoSurface: PlatformViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator() }

    #if os(iOS)
    func makeUIView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.webView = view
    }
    #else
    func makeNSView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.webView = view
    }
    #endif

    final class Coordinator: NSObject, WKScriptMessageHandler {
        let id = UUID().uuidString
        weak var webView: WKWebView?
        private var observer: NSObjectProtocol?

        override init() {
            super.init()
            observer = NotificationCenter.default.addObserver(
                forName: veilPauseWebVideos,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let self else { return }
                if let source = note.object as? String, source == self.id { return }
                self.webView?.evaluateJavaScript("document.getElementById('v')?.pause()")
            }
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "veilPlay" else { return }
            NotificationCenter.default.post(name: veilPauseWebVideos, object: id)
            Task { @MainActor in VideoPlaybackCenter.shared.pause() }
        }
    }

    private func makeWebView(coordinator: Coordinator) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(coordinator, name: "veilPlay")
        #if os(iOS)
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        #endif
        let view = WKWebView(frame: .zero, configuration: config)
        #if os(macOS)
        view.setValue(false, forKey: "drawsBackground")
        view.underPageBackgroundColor = .clear
        #else
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        #endif
        coordinator.webView = view
        view.loadHTMLString(html, baseURL: nil)
        return view
    }

    private var html: String {
        let src = url.absoluteString
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        return """
        <!doctype html><html><head><meta name=viewport content='width=device-width,initial-scale=1'>
        <style>
        html,body{margin:0;height:100%;background:transparent;overflow:hidden;font-family:-apple-system,system-ui,sans-serif}
        #wrap{position:relative;width:100%;height:100%;display:flex;align-items:center;justify-content:center}
        video{width:100%;height:100%;object-fit:contain;background:transparent}
        #bar{position:absolute;left:10px;right:10px;bottom:8px;display:flex;align-items:center;gap:9px;padding:7px 9px;border:1px solid rgba(255,255,255,.16);border-radius:14px;background:rgba(12,10,18,.78);backdrop-filter:blur(12px)}
        button{border:0;background:rgba(167,139,250,.18);color:#f2eef9;width:30px;height:30px;border-radius:15px;font-size:14px;line-height:1;display:grid;place-items:center}
        input[type=range]{flex:1;accent-color:#b79cff;height:4px;margin:0}
        #time{font-size:10px;color:rgba(255,255,255,.8);min-width:76px;text-align:right}
        #err{position:absolute;color:#ffb3c0;font-size:12px;text-align:center;padding:20px}
        </style></head><body><div id=wrap>
        <video id=v playsinline preload=metadata src="\(src)"></video>
        <div id=err></div>
        <div id=bar><button id=play>▶</button><input id=seek type=range min=0 max=100 value=0 step=.1><span id=time>0:00 / 0:00</span><button id=mute>🔊</button></div>
        </div><script>
        const v=document.getElementById('v'),p=document.getElementById('play'),s=document.getElementById('seek'),t=document.getElementById('time'),m=document.getElementById('mute'),e=document.getElementById('err');
        const fmt=x=>{if(!isFinite(x)||x<0)return '0:00';let q=Math.round(x),h=Math.floor(q/3600),mm=Math.floor(q%3600/60),ss=q%60;return h?h+':'+String(mm).padStart(2,'0')+':'+String(ss).padStart(2,'0'):mm+':'+String(ss).padStart(2,'0')};
        function sync(){if(v.duration&&isFinite(v.duration)){s.max=v.duration;s.value=v.currentTime}t.textContent=fmt(v.currentTime)+' / '+fmt(v.duration)}
        p.onclick=()=>{ if(v.paused){ window.webkit.messageHandlers.veilPlay.postMessage(1); v.play() } else { v.pause() } };v.onplay=()=>p.textContent='❚❚';v.onpause=()=>p.textContent='▶';v.ontimeupdate=sync;v.onloadedmetadata=sync;v.onerror=()=>{e.textContent='This clip could not be decoded on this device.'};
        s.oninput=()=>{v.currentTime=Number(s.value)};m.onclick=()=>{v.muted=!v.muted;m.textContent=v.muted?'🔇':'🔊'};
        </script></body></html>
        """
    }
}
