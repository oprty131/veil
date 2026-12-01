import SwiftUI
import VeilCore

// The asset catalog ships with the app, not with the VeilUI framework. Resolve
// the bundle that actually contains Assets.car: Bundle.main in the app, and the
// containing bundle when the view is rendered from a test target.
private final class VeilBundleToken {}

enum VeilAssets {
    static let bundle: Bundle = {
        var candidates: [Bundle] = [Bundle.main]
        #if SWIFT_PACKAGE
        candidates.append(Bundle.module)
        #endif
        candidates.append(Bundle(for: VeilBundleToken.self))
        for candidate in candidates where candidate.path(forResource: "Assets", ofType: "car") != nil {
            return candidate
        }
        return Bundle.main
    }()
}

let veilResources = VeilAssets.bundle

public enum VeilTheme {
    public static let background = Color(hex: 0x08090F)
    public static let panel = Color(hex: 0x0F1018)
    public static let elevated = Color(hex: 0x151624)
    public static let border = Color.white.opacity(0.075)
    public static let violet = Color(hex: 0xA78BFA)
    public static let violetDeep = Color(hex: 0x7C5CFC)
    public static let mint = Color(hex: 0x5EEAD4)
    public static let text = Color(hex: 0xF3F1FA)
    public static let muted = Color(hex: 0x8E8AA6)
    public static let danger = Color(hex: 0xFB7185)
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

public struct VeilBackdrop: View {
    public init() {}
    public var body: some View {
        ZStack {
            VeilTheme.background
            RadialGradient(
                colors: [VeilTheme.violet.opacity(0.18), .clear],
                center: .init(x: 0.08, y: 0.02),
                startRadius: 10,
                endRadius: 700
            )
            RadialGradient(
                colors: [Color(hex: 0x2563EB).opacity(0.10), .clear],
                center: .init(x: 0.92, y: 0.95),
                startRadius: 10,
                endRadius: 650
            )
        }
        .ignoresSafeArea()
    }
}

public struct VeilLogo: View {
    public var size: CGFloat
    public var bundle: Bundle
    public init(size: CGFloat = 42, bundle: Bundle? = nil) {
        self.size = size
        self.bundle = bundle ?? VeilAssets.bundle
    }
    public var body: some View {
        Image("VeilMark", bundle: bundle)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
            )
            .shadow(color: VeilTheme.violet.opacity(0.25), radius: 14, y: 6)
    }
}

public struct AvatarView: View {
    public let name: String
    public let url: String?
    public var size: CGFloat
    public var online: Bool

    public init(name: String, url: String? = nil, size: CGFloat = 42, online: Bool = false) {
        self.name = name
        self.url = url
        self.size = size
        self.online = online
    }

    private var hue: Double { VeilFormat.hue(name) / 360 }
    @State private var retryCount = 0

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let url, let parsed = URL(string: url) {
                    AsyncImage(url: parsed) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            fallback
                                .onAppear {
                                    if case .failure = phase, retryCount < 2 {
                                        Task {
                                            try? await Task.sleep(nanoseconds: 400_000_000)
                                            retryCount += 1
                                        }
                                    }
                                }
                        }
                    }
                    .id("\(url)-\(retryCount)")
                } else {
                    fallback
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.10), lineWidth: 1))

            if online {
                Circle()
                    .fill(VeilTheme.mint)
                    .frame(width: size * 0.26, height: size * 0.26)
                    .overlay(Circle().stroke(VeilTheme.panel, lineWidth: 2))
                    .offset(x: 1, y: 1)
            }
        }
        .frame(width: size, height: size)
    }

    private var fallback: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(hue: hue, saturation: 0.58, brightness: 0.78),
                    Color(hue: hue, saturation: 0.62, brightness: 0.48),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(VeilFormat.initials(name))
                .font(.system(size: size * 0.34, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.94))
        }
    }
}

public struct VeilTag: View {
    public let text: String
    public var color: Color
    public init(_ text: String, color: Color = VeilTheme.violet) {
        self.text = text; self.color = color
    }
    public var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .tracking(0.6)
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.11), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.18), lineWidth: 1))
    }
}

public struct VeilPrimaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.headline, design: .rounded, weight: .semibold))
            .foregroundStyle(Color(hex: 0x0B0714))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(
                LinearGradient(colors: [Color(hex: 0xC4B5FD), VeilTheme.violet],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .shadow(color: VeilTheme.violet.opacity(configuration.isPressed ? 0.18 : 0.32), radius: 16, y: 7)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

public struct VeilField: View {
    public let title: String
    public let icon: String
    @Binding public var text: String
    public var secure: Bool
    @State private var revealed = false

    public init(_ title: String, icon: String, text: Binding<String>, secure: Bool = false) {
        self.title = title
        self.icon = icon
        self._text = text
        self.secure = secure
    }

    public var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(VeilTheme.muted)
                .frame(width: 18)
            Group {
                if secure && !revealed {
                    SecureField(title, text: $text)
                } else {
                    TextField(title, text: $text)
                }
            }
            .textFieldStyle(.plain)
            .font(.system(.body, design: .rounded))
            .foregroundStyle(VeilTheme.text)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif

            if secure {
                Button {
                    revealed.toggle()
                } label: {
                    Image(systemName: revealed ? "eye.slash.fill" : "eye.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(VeilTheme.muted)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("password-eye")
                .accessibilityLabel(revealed ? "Hide password" : "Show password")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(VeilTheme.elevated.opacity(0.8), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(VeilTheme.border, lineWidth: 1))
    }
}

public extension View {
    @ViewBuilder func veilHelp(_ text: String) -> some View {
        #if os(macOS)
        self.help(text)
        #else
        self
        #endif
    }
}

public struct VeilEmptyState: View {
    public let icon: String
    public let title: String
    public let message: String
    public init(icon: String, title: String, message: String) {
        self.icon = icon; self.title = title; self.message = message
    }
    public var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(VeilTheme.violet)
                .frame(width: 64, height: 64)
                .background(VeilTheme.violet.opacity(0.10), in: Circle())
            Text(title).font(.system(.title3, design: .rounded, weight: .semibold)).foregroundStyle(VeilTheme.text)
            Text(message)
                .font(.system(.subheadline, design: .rounded))
                .foregroundStyle(VeilTheme.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
        }
        .padding(30)
    }
}
