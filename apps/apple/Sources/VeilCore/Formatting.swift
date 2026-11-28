import Foundation

public enum VeilFormat {
    public static func date(_ iso: String?) -> Date? {
        guard let iso, !iso.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let value = fractional.date(from: iso) { return value }
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        return basic.date(from: iso)
    }

    public static func clock(_ iso: String) -> String {
        guard let date = date(iso) else { return "" }
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }

    public static func shortStamp(_ iso: String) -> String {
        guard let date = date(iso) else { return "" }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return clock(iso) }
        if let days = calendar.dateComponents([.day], from: date, to: Date()).day, days < 6 {
            let formatter = DateFormatter()
            formatter.dateFormat = "EEE"
            return formatter.string(from: date)
        }
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMM d")
        return formatter.string(from: date)
    }

    public static func dayLabel(_ iso: String) -> String {
        guard let date = date(iso) else { return "" }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE, MMMM d"
        return formatter.string(from: date)
    }

    public static func duration(milliseconds: Int) -> String {
        let total = max(0, milliseconds / 1000)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    public static func bytes(_ value: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: Int64(value))
    }

    public static func initials(_ name: String) -> String {
        let parts = name.split(whereSeparator: { $0 == " " || $0 == "_" }).prefix(2)
        let letters = parts.compactMap { $0.first }.map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "?" : letters
    }

    public static func hue(_ name: String) -> Double {
        var value = 0
        for scalar in name.unicodeScalars { value = (value * 31 + Int(scalar.value)) % 360 }
        return Double(value)
    }

    public static func preview(_ message: Message?) -> String {
        guard let message else { return "No messages yet" }
        if message.deletedAt != nil { return "Message deleted" }
        switch message.type {
        case "image": return message.body.caption.map { "Photo · \($0)" } ?? "Photo"
        case "video": return "Video"
        case "audio": return "Voice message"
        case "file": return message.attachments.first?.filename ?? "File"
        case "call": return "Call"
        default: return message.body.text ?? "Message"
        }
    }

    public static func relativeTime(_ iso: String) -> String {
        guard let date = date(iso) else { return "" }
        let seconds = Date().timeIntervalSince(date)
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if seconds < 86400 { return "\(Int(seconds / 3600))h" }
        return shortStamp(iso)
    }
}