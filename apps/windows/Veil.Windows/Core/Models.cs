using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Veil.Windows.Core;

public abstract class ObservableObject : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    protected bool Set<T>(ref T field, T value, [CallerMemberName] string? property = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        OnPropertyChanged(property);
        return true;
    }

    protected void OnPropertyChanged([CallerMemberName] string? property = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(property));
}

public sealed class User
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("username")] public string Username { get; set; } = "";
    [JsonPropertyName("displayName")] public string DisplayName { get; set; } = "";
    [JsonPropertyName("avatarUrl")] public string? AvatarUrl { get; set; }
    [JsonPropertyName("lastSeenAt")] public string? LastSeenAt { get; set; }

    [JsonIgnore]
    public string Initials
    {
        get
        {
            var name = string.IsNullOrWhiteSpace(DisplayName) ? Username : DisplayName;
            var words = name.Split(new[] { ' ', '_', '-' }, StringSplitOptions.RemoveEmptyEntries).Take(2);
            var value = string.Concat(words.Select(word => char.ToUpperInvariant(word[0])));
            return string.IsNullOrEmpty(value) ? "?" : value;
        }
    }
}

public sealed class Device
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("platform")] public string Platform { get; set; } = "windows";
}

public sealed class MessageBody
{
    [JsonPropertyName("text")] public string? Text { get; set; }
    [JsonPropertyName("caption")] public string? Caption { get; set; }
    [JsonPropertyName("attachmentIds")] public List<string>? AttachmentIds { get; set; }
    [JsonPropertyName("callId")] public string? CallId { get; set; }
    [JsonPropertyName("replyAttachmentId")] public string? ReplyAttachmentId { get; set; }
}

public sealed class Attachment
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("kind")] public string Kind { get; set; } = "file";
    [JsonPropertyName("filename")] public string Filename { get; set; } = "attachment";
    [JsonPropertyName("mime")] public string Mime { get; set; } = "application/octet-stream";
    [JsonPropertyName("bytes")] public long Bytes { get; set; }
    [JsonPropertyName("width")] public long? Width { get; set; }
    [JsonPropertyName("height")] public long? Height { get; set; }
    [JsonPropertyName("durationMs")] public long? DurationMs { get; set; }
    [JsonPropertyName("url")] public string Url { get; set; } = "";
    [JsonPropertyName("sha256")] public string? Sha256 { get; set; }

    [JsonIgnore] public bool IsImage => Kind == "image";
    [JsonIgnore] public bool IsVideo => Kind == "video";
}

public sealed class Message
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("seq")] public string Seq { get; set; } = "0";
    [JsonPropertyName("conversationId")] public string ConversationId { get; set; } = "";
    [JsonPropertyName("senderId")] public string? SenderId { get; set; }
    [JsonPropertyName("clientId")] public string? ClientId { get; set; }
    [JsonPropertyName("type")] public string Type { get; set; } = "text";
    [JsonPropertyName("body")] public MessageBody Body { get; set; } = new();
    [JsonPropertyName("attachments")] public List<Attachment> Attachments { get; set; } = new();
    [JsonPropertyName("createdAt")] public string CreatedAt { get; set; } = "";
    [JsonPropertyName("editedAt")] public string? EditedAt { get; set; }
    [JsonPropertyName("deletedAt")] public string? DeletedAt { get; set; }
    [JsonPropertyName("archived")] public bool? Archived { get; set; }
}

public sealed class Conversation : ObservableObject
{
    private int _unreadCount;
    private Message? _lastMessage;

    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("kind")] public string Kind { get; set; } = "direct";
    [JsonPropertyName("title")] public string? Title { get; set; }
    [JsonPropertyName("avatarUrl")] public string? AvatarUrl { get; set; }
    [JsonPropertyName("members")] public List<User> Members { get; set; } = new();
    [JsonPropertyName("lastMessage")]
    public Message? LastMessage
    {
        get => _lastMessage;
        set { _lastMessage = value; OnPropertyChanged(); OnPropertyChanged(nameof(Preview)); OnPropertyChanged(nameof(TimeText)); }
    }
    [JsonPropertyName("unreadCount")]
    public int UnreadCount
    {
        get => _unreadCount;
        set { _unreadCount = value; OnPropertyChanged(); OnPropertyChanged(nameof(ShowUnread)); OnPropertyChanged(nameof(UnreadLabel)); }
    }
    [JsonPropertyName("lastReadSeq")] public string LastReadSeq { get; set; } = "0";
    [JsonPropertyName("latestSeq")] public string LatestSeq { get; set; } = "0";
    [JsonPropertyName("mutedUntil")] public string? MutedUntil { get; set; }
    [JsonPropertyName("retentionDays")] public int? RetentionDays { get; set; }
    [JsonPropertyName("createdAt")] public string CreatedAt { get; set; } = "";

    [JsonIgnore] public string DisplayTitle { get; set; } = "Direct message";
    [JsonIgnore] public string Initials { get; set; } = "?";
    [JsonIgnore] public string Preview { get; set; } = "No messages yet";
    [JsonIgnore] public string TimeText { get; set; } = "";
    [JsonIgnore] public bool ShowUnread => UnreadCount > 0;
    [JsonIgnore] public string UnreadLabel => UnreadCount > 99 ? "99+" : UnreadCount.ToString();

    public User? Peer(string? me) => Members.FirstOrDefault(member => member.Id != me) ?? Members.FirstOrDefault();

    public void Refresh(string? me)
    {
        var peer = Peer(me);
        DisplayTitle = string.IsNullOrWhiteSpace(Title) ? peer?.DisplayName ?? peer?.Username ?? "Direct message" : Title!;
        Initials = InitialsOf(DisplayTitle);
        Preview = PreviewOf(LastMessage);
        TimeText = LastMessage is null ? "" : RelativeTime(LastMessage.CreatedAt);
        OnPropertyChanged(nameof(DisplayTitle));
        OnPropertyChanged(nameof(Initials));
        OnPropertyChanged(nameof(Preview));
        OnPropertyChanged(nameof(TimeText));
    }

    private static string InitialsOf(string name)
    {
        var words = name.Split(new[] { ' ', '_', '-' }, StringSplitOptions.RemoveEmptyEntries).Take(2);
        var value = string.Concat(words.Select(word => char.ToUpperInvariant(word[0])));
        return string.IsNullOrEmpty(value) ? "?" : value;
    }

    private static string PreviewOf(Message? message)
    {
        if (message is null) return "No messages yet";
        if (message.DeletedAt is not null) return "Message deleted";
        return message.Type switch
        {
            "image" => string.IsNullOrWhiteSpace(message.Body.Caption) ? "Photo" : $"Photo · {message.Body.Caption}",
            "video" => "Video",
            "audio" => "Voice message",
            "file" => message.Attachments.FirstOrDefault()?.Filename ?? "File",
            _ => message.Body.Text ?? "Message",
        };
    }

    private static string RelativeTime(string iso)
    {
        if (!DateTimeOffset.TryParse(iso, out var time)) return "";
        var local = time.ToLocalTime();
        if (local.Date == DateTimeOffset.Now.Date) return local.ToString("h:mm tt");
        if (local > DateTimeOffset.Now.AddDays(-6)) return local.ToString("ddd");
        return local.ToString("MMM d");
    }
}

public sealed class ServerSession
{
    [JsonPropertyName("baseUrl")] public string BaseUrl { get; set; } = "";
    [JsonPropertyName("accessToken")] public string AccessToken { get; set; } = "";
    [JsonPropertyName("refreshToken")] public string RefreshToken { get; set; } = "";
    [JsonPropertyName("deviceId")] public string DeviceId { get; set; } = "";
    [JsonPropertyName("user")] public User User { get; set; } = new();
}

public sealed class AuthResult
{
    [JsonPropertyName("session")] public ServerSession Session { get; set; } = new();
    [JsonPropertyName("conversations")] public List<Conversation> Conversations { get; set; } = new();
}

public sealed class OpenResult
{
    [JsonPropertyName("conversation")] public Conversation? Conversation { get; set; }
    [JsonPropertyName("messages")] public List<Message> Messages { get; set; } = new();
    [JsonPropertyName("hasMore")] public bool HasMore { get; set; }
}

public sealed class MessagePage
{
    [JsonPropertyName("messages")] public List<Message> Messages { get; set; } = new();
    [JsonPropertyName("hasMore")] public bool HasMore { get; set; }
}

public sealed class SearchHit
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("conversationId")] public string ConversationId { get; set; } = "";
    [JsonPropertyName("text")] public string Text { get; set; } = "";
    [JsonPropertyName("createdAt")] public string CreatedAt { get; set; } = "";
    [JsonPropertyName("senderName")] public string? SenderName { get; set; }
    [JsonPropertyName("title")] public string? Title { get; set; }
}

public sealed class MediaPath
{
    [JsonPropertyName("path")] public string Path { get; set; } = "";
}

public sealed class ArchiveRun
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("finished_at")] public string? FinishedAt { get; set; }
    [JsonPropertyName("messages_archived")] public int? MessagesArchived { get; set; }
    [JsonPropertyName("bytes")] public string? Bytes { get; set; }
    [JsonPropertyName("error")] public string? Error { get; set; }
}

public sealed class ArchiveStatus
{
    [JsonPropertyName("telegramConfigured")] public bool TelegramConfigured { get; set; }
    [JsonPropertyName("archiveAfterDays")] public int ArchiveAfterDays { get; set; } = 30;
    [JsonPropertyName("segments")] public int Segments { get; set; }
    [JsonPropertyName("segmentBytes")] public long SegmentBytes { get; set; }
    [JsonPropertyName("archivedAttachments")] public int ArchivedAttachments { get; set; }
    [JsonPropertyName("archivedAttachmentBytes")] public long ArchivedAttachmentBytes { get; set; }
    [JsonPropertyName("recentRuns")] public List<ArchiveRun> RecentRuns { get; set; } = new();
}

public sealed class CallDto
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("conversationId")] public string ConversationId { get; set; } = "";
    [JsonPropertyName("initiatorId")] public string InitiatorId { get; set; } = "";
    [JsonPropertyName("mode")] public string Mode { get; set; } = "audio";
    [JsonPropertyName("provider")] public string Provider { get; set; } = "sfu";
    [JsonPropertyName("status")] public string Status { get; set; } = "ringing";
    [JsonPropertyName("participants")] public List<CallParticipant> Participants { get; set; } = new();
    [JsonPropertyName("roomName")] public string? RoomName { get; set; }
    [JsonPropertyName("startedAt")] public string? StartedAt { get; set; }
    [JsonPropertyName("endedAt")] public string? EndedAt { get; set; }
    [JsonPropertyName("createdAt")] public string CreatedAt { get; set; } = "";
}

public sealed class CallParticipant
{
    [JsonPropertyName("userId")] public string UserId { get; set; } = "";
    [JsonPropertyName("state")] public string State { get; set; } = "invited";
}

public sealed class CallToken
{
    [JsonPropertyName("provider")] public string Provider { get; set; } = "sfu";
    [JsonPropertyName("url")] public string? Url { get; set; }
    [JsonPropertyName("iceServers")] public JsonElement? IceServers { get; set; }
}

public sealed class CallSignalFrame
{
    [JsonPropertyName("callId")] public string CallId { get; set; } = "";
    [JsonPropertyName("from")] public string From { get; set; } = "";
    [JsonPropertyName("data")] public JsonElement Data { get; set; }
}

public sealed class CallEventFrame
{
    [JsonPropertyName("call")] public CallDto? Call { get; set; }
}

public sealed class ProfileFrame
{
    [JsonPropertyName("user")] public User? User { get; set; }
}

public sealed class MessageView : ObservableObject
{
    public MessageView(Message message, Conversation conversation, string? me)
    {
        Message = message;
        IsMine = message.SenderId == me;
        SenderName = IsMine
            ? "You"
            : conversation.Members.FirstOrDefault(member => member.Id == message.SenderId)?.DisplayName ?? "Member";
        TimeText = FormatClock(message.CreatedAt);
        Attachments = new ObservableCollection<AttachmentView>(
            message.Attachments.Select(item => new AttachmentView(item) { Parent = this }));
    }

    public Message Message { get; }
    public bool IsMine { get; }
    public string SenderName { get; }
    public string Id => Message.Id;
    public string ConversationId => Message.ConversationId;
    public string TimeText { get; }
    public ObservableCollection<AttachmentView> Attachments { get; }
    public bool HasAttachments => Attachments.Count > 0;
    public bool IsDeleted => Message.DeletedAt is not null;
    public string Text => IsDeleted
        ? "This message was deleted"
        : Message.Type == "call"
            ? "Call started"
            : Message.Body.Text ?? Message.Body.Caption ?? "";
    public bool HasText => !string.IsNullOrWhiteSpace(Text);
    public bool ShowSender => !IsMine;
    public bool Archived => Message.Archived == true;

    public async Task LoadAttachmentsAsync(NativeCore core, IDictionary<string, string> cache)
    {
        foreach (var attachment in Attachments)
        {
            await attachment.LoadAsync(core, cache);
        }
    }

    private static string FormatClock(string iso) =>
        DateTimeOffset.TryParse(iso, out var value) ? value.ToLocalTime().ToString("h:mm tt") : "";
}

public sealed class AttachmentView : ObservableObject
{
    private string? _localPath;
    private ImageSource? _imageSource;

    public AttachmentView(Attachment attachment) => Attachment = attachment;

    public Attachment Attachment { get; }
    public MessageView? Parent { get; set; }
    public string Filename => Attachment.Filename;
    public string DisplayName => Attachment.Kind == "file" ? Attachment.Filename : "Attachment";
    public string SizeText => FormatBytes(Attachment.Bytes);
    public bool IsImage => Attachment.IsImage;
    public bool IsVideo => Attachment.IsVideo;
    public string? LocalPath => _localPath;
    public ImageSource? ImageSource => _imageSource;
    public bool ShowImage => IsImage && _imageSource is not null;
    public bool ShowFile => !ShowImage;

    public async Task LoadAsync(NativeCore core, IDictionary<string, string> cache)
    {
        if (!cache.TryGetValue(Attachment.Id, out var path))
        {
            path = (await core.SendAsync<MediaPath>("media.download", Attachment)).Path;
            cache[Attachment.Id] = path;
        }
        _localPath = path;
        OnPropertyChanged(nameof(LocalPath));
        if (!IsImage) return;
        try
        {
            var bitmap = new BitmapImage();
            bitmap.BeginInit();
            bitmap.CacheOption = BitmapCacheOption.OnLoad;
            bitmap.UriSource = new Uri(path, UriKind.Absolute);
            bitmap.EndInit();
            bitmap.Freeze();
            _imageSource = bitmap;
            OnPropertyChanged(nameof(ImageSource));
            OnPropertyChanged(nameof(ShowImage));
            OnPropertyChanged(nameof(ShowFile));
        }
        catch
        {
            // The file can still be opened from the card if the preview fails.
        }
    }

    private static string FormatBytes(long value)
    {
        string[] units = { "B", "KB", "MB", "GB" };
        var size = (double)value;
        var unit = 0;
        while (size >= 1024 && unit < units.Length - 1) { size /= 1024; unit++; }
        return $"{size:0.#} {units[unit]}";
    }
}
