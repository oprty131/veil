import Foundation

public enum VeilFormat {
    // Formatters are expensive (ISO8601DateFormatter allocates a parser);
    // rebuilding them for every visible row was the main source of scroll jank.
    private static let fractionalISO: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let basicISO: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()
    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE"
        return formatter
    }()
    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMM d")
        return formatter
    }()
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE, MMMM d"
        return formatter
    }()
    private static let callStampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d/yy, h:mm a"
        return formatter
    }()
    private static let callStampCache = NSCache<NSString, NSString>()

    private final class DateBox {
        let value: Date
        init(_ value: Date) { self.value = value }
    }

    private static let dateCache = NSCache<NSString, DateBox>()
    private static let clockCache = NSCache<NSString, NSString>()
    private static let shortCache = NSCache<NSString, NSString>()
    private static let dayCache = NSCache<NSString, NSString>()

    public static func date(_ iso: String?) -> Date? {
        guard let iso, !iso.isEmpty else { return nil }
        let key = iso as NSString
        if let hit = dateCache.object(forKey: key) { return hit.value }
        let value = fractionalISO.date(from: iso) ?? basicISO.date(from: iso)
        if let value { dateCache.setObject(DateBox(value), forKey: key) }
        return value
    }

    public static func clock(_ iso: String) -> String {
        let key = iso as NSString
        if let hit = clockCache.object(forKey: key) { return hit as String }
        guard let date = date(iso) else { return "" }
        let value = clockFormatter.string(from: date)
        clockCache.setObject(value as NSString, forKey: key)
        return value
    }

    public static func shortStamp(_ iso: String) -> String {
        let key = iso as NSString
        if let hit = shortCache.object(forKey: key) { return hit as String }
        guard let date = date(iso) else { return "" }
        let calendar = Calendar.current
        let value: String
        if calendar.isDateInToday(date) {
            value = clock(iso)
        } else if let days = calendar.dateComponents([.day], from: date, to: Date()).day, days < 6 {
            value = weekdayFormatter.string(from: date)
        } else {
            value = monthDayFormatter.string(from: date)
        }
        shortCache.setObject(value as NSString, forKey: key)
        return value
    }

    public static func callStamp(_ iso: String) -> String {
        let key = iso as NSString
        if let hit = callStampCache.object(forKey: key) { return hit as String }
        guard let date = date(iso) else { return "" }
        let value = callStampFormatter.string(from: date)
        callStampCache.setObject(value as NSString, forKey: key)
        return value
    }

    public static func dayLabel(_ iso: String) -> String {
        let key = iso as NSString
        if let hit = dayCache.object(forKey: key) { return hit as String }
        guard let date = date(iso) else { return "" }
        let calendar = Calendar.current
        let value: String
        if calendar.isDateInToday(date) {
            value = "Today"
        } else if calendar.isDateInYesterday(date) {
            value = "Yesterday"
        } else {
            value = dayFormatter.string(from: date)
        }
        dayCache.setObject(value as NSString, forKey: key)
        return value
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