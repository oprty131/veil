package app.veil.mobile.ui

import android.content.Context
import android.text.format.Formatter
import app.veil.mobile.core.Message
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

object VeilFormat {
    private val clockFormatter = DateTimeFormatter.ofPattern("h:mm a", Locale.getDefault())
    private val weekdayFormatter = DateTimeFormatter.ofPattern("EEE", Locale.getDefault())
    private val shortFormatter = DateTimeFormatter.ofPattern("MMM d", Locale.getDefault())
    private val dayFormatter = DateTimeFormatter.ofPattern("EEEE, MMMM d", Locale.getDefault())
    private val callStampFormatter = DateTimeFormatter.ofPattern("M/d/yy, h:mm a", Locale.getDefault())

    fun instant(iso: String?): Instant? = iso?.let { runCatching { Instant.parse(it) }.getOrNull() }

    fun clock(iso: String): String = instant(iso)?.atZone(ZoneId.systemDefault())?.format(clockFormatter) ?: ""

    fun shortStamp(iso: String): String {
        val zoned = instant(iso)?.atZone(ZoneId.systemDefault()) ?: return ""
        val today = LocalDate.now()
        if (zoned.toLocalDate() == today) return zoned.format(clockFormatter)
        if (zoned.toLocalDate().isAfter(today.minusDays(6))) return zoned.format(weekdayFormatter)
        return zoned.format(shortFormatter)
    }

    fun callStamp(iso: String): String =
        instant(iso)?.atZone(ZoneId.systemDefault())?.format(callStampFormatter) ?: ""

    fun dayLabel(iso: String): String {
        val zoned = instant(iso)?.atZone(ZoneId.systemDefault()) ?: return ""
        val today = LocalDate.now()
        return when (zoned.toLocalDate()) {
            today -> "Today"
            today.minusDays(1) -> "Yesterday"
            else -> zoned.format(dayFormatter)
        }
    }

    fun sameDay(a: String, b: String): Boolean {
        val left = instant(a)?.atZone(ZoneId.systemDefault())?.toLocalDate() ?: return false
        val right = instant(b)?.atZone(ZoneId.systemDefault())?.toLocalDate() ?: return false
        return left == right
    }

    fun bytes(context: Context, value: Long): String = Formatter.formatShortFileSize(context, value)

    fun duration(milliseconds: Int): String {
        val total = (milliseconds.coerceAtLeast(0) / 1000)
        return "%d:%02d".format(total / 60, total % 60)
    }

    fun initials(name: String): String {
        val words = name.split(' ', '_').filter { it.isNotBlank() }.take(2)
        val value = words.mapNotNull { it.firstOrNull()?.uppercaseChar() }.joinToString("")
        return value.ifEmpty { "?" }
    }

    fun hue(name: String): Float {
        var value = 0
        for (char in name) value = (value * 31 + char.code) % 360
        return value.toFloat()
    }

    fun preview(message: Message?): String {
        if (message == null) return "No messages yet"
        if (message.deletedAt != null) return "Message deleted"
        return when (message.type) {
            "image" -> message.body.caption?.takeIf { it.isNotBlank() }?.let { "Photo · $it" } ?: "Photo"
            "video" -> "Video"
            "audio" -> "Voice message"
            "file" -> message.attachments.firstOrNull()?.filename ?: "File"
            "call" -> "Call"
            else -> message.body.text ?: "Message"
        }
    }
}
