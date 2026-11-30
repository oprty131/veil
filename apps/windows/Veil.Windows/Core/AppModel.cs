using System.Collections.ObjectModel;
using System.IO;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace Veil.Windows.Core;

public enum AppPhase
{
    Loading,
    SignedOut,
    Ready,
    Failed,
}

public sealed class AppModel : ObservableObject, IDisposable
{
    private readonly SessionStore _store = new();
    private readonly Dictionary<string, string> _mediaCache = new();
    private readonly DispatcherTimer _typingTimer;
    private NativeCore? _core;
    private ServerSession? _session;
    private Conversation? _selected;
    private AppPhase _phase = AppPhase.Loading;
    private string _draft = "";
    private string _serverUrl;
    private string? _error;
    private bool _busy;
    private bool _realtimeConnected;
    private bool _hasMore;
    private string _typingText = "";
    private ArchiveStatus? _archive;
    private CallDto? _activeCall;
    private CallDto? _incomingCall;
    private string _callStatus = "";

    public AppModel()
    {
        _serverUrl = _store.LoadServerUrl();
        _typingTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(4) };
        _typingTimer.Tick += (_, _) =>
        {
            _typingTimer.Stop();
            TypingText = "";
        };
    }

    public ObservableCollection<Conversation> Conversations { get; } = new();
    public ObservableCollection<MessageView> Messages { get; } = new();
    public ObservableCollection<User> People { get; } = new();
    public ObservableCollection<SearchHit> SearchHits { get; } = new();

    public event Action<CallSignalFrame>? CallSignalReceived;
    public event Action<CallDto?>? ActiveCallChanged;

    public CallDto? ActiveCall
    {
        get => _activeCall;
        private set
        {
            if (Set(ref _activeCall, value))
            {
                OnPropertyChanged(nameof(HasActiveCall));
                ActiveCallChanged?.Invoke(value);
            }
        }
    }

    public bool HasActiveCall => _activeCall is not null;

    public CallDto? IncomingCall
    {
        get => _incomingCall;
        private set
        {
            if (Set(ref _incomingCall, value))
            {
                OnPropertyChanged(nameof(HasIncomingCall));
                OnPropertyChanged(nameof(IncomingCallTitle));
            }
        }
    }

    public bool HasIncomingCall => _incomingCall is not null;

    public string IncomingCallTitle
    {
        get
        {
            var call = _incomingCall;
            if (call is null) return "";
            var conversation = Conversations.FirstOrDefault(item => item.Id == call.ConversationId);
            var who = conversation?.Peer(Me)?.DisplayName ?? conversation?.DisplayTitle ?? "Someone";
            return call.Mode == "video" ? $"{who} is video calling" : $"{who} is calling";
        }
    }

    public string CallStatus
    {
        get => _callStatus;
        private set => Set(ref _callStatus, value);
    }

    public AppPhase Phase
    {
        get => _phase;
        private set
        {
            if (Set(ref _phase, value))
            {
                OnPropertyChanged(nameof(IsSignedIn));
                OnPropertyChanged(nameof(IsLoading));
            }
        }
    }

    public bool IsSignedIn => _phase == AppPhase.Ready;
    public bool IsLoading => _phase == AppPhase.Loading;

    public ServerSession? Session => _session;
    public User? CurrentUser => _session?.User;
    public string? Me => _session?.User.Id;

    public Conversation? SelectedConversation
    {
        get => _selected;
        private set
        {
            if (Set(ref _selected, value))
            {
                OnPropertyChanged(nameof(HasSelection));
                OnPropertyChanged(nameof(HeaderTitle));
                OnPropertyChanged(nameof(HeaderSubtitle));
            }
        }
    }

    public bool HasSelection => SelectedConversation is not null;
    public string HeaderTitle => SelectedConversation?.DisplayTitle ?? "";
    public string HeaderSubtitle
    {
        get
        {
            if (TypingText.Length > 0) return TypingText;
            var username = SelectedConversation?.Peer(Me)?.Username;
            return string.IsNullOrWhiteSpace(username) ? "Direct message" : $"@{username}";
        }
    }

    public string Draft
    {
        get => _draft;
        set => Set(ref _draft, value);
    }

    public string ServerUrl
    {
        get => _serverUrl;
        set => Set(ref _serverUrl, value);
    }

    public string? Error
    {
        get => _error;
        private set => Set(ref _error, value);
    }

    public bool IsBusy
    {
        get => _busy;
        private set => Set(ref _busy, value);
    }

    public bool RealtimeConnected
    {
        get => _realtimeConnected;
        private set
        {
            if (Set(ref _realtimeConnected, value)) OnPropertyChanged(nameof(Connectivity));
        }
    }

    public string Connectivity => RealtimeConnected ? "realtime live" : "realtime offline";

    public bool HasMore
    {
        get => _hasMore;
        private set => Set(ref _hasMore, value);
    }

    public string TypingText
    {
        get => _typingText;
        private set
        {
            if (Set(ref _typingText, value)) OnPropertyChanged(nameof(HeaderSubtitle));
        }
    }

    public ArchiveStatus? Archive
    {
        get => _archive;
        private set => Set(ref _archive, value);
    }

    private NativeCore Core => _core ?? throw new InvalidOperationException("The Veil core is not running.");

    public async Task InitializeAsync()
    {
        Phase = AppPhase.Loading;
        try
        {
            if (_core is not null)
            {
                _core.EventReceived -= OnCoreEvent;
                _core.Dispose();
                _core = null;
            }
            _core = new NativeCore(_store.CoreDirectory);
            _core.EventReceived += OnCoreEvent;
        }
        catch (Exception error)
        {
            Error = error.Message;
            Phase = AppPhase.Failed;
            return;
        }

        var saved = _store.LoadSession();
        if (saved is null)
        {
            Phase = AppPhase.SignedOut;
            return;
        }
        if (saved.BaseUrl.Contains("localhost") || saved.BaseUrl.Contains("10.0.2.2"))
        {
            saved.BaseUrl = SessionStore.HostedServer;
            _store.SaveSession(saved);
        }

        try
        {
            var restored = await Core.SendAsync<AuthResult>("auth.restore", new { session = saved });
            await ApplyAuthAsync(restored);
        }
        catch
        {
            _store.ClearSession();
            _session = null;
            Phase = AppPhase.SignedOut;
        }
    }

    public async Task LoginAsync(string username, string password)
    {
        IsBusy = true;
        Error = null;
        try
        {
            var result = await Core.SendAsync<AuthResult>("auth.login", new
            {
                baseUrl = NormalizedServer(),
                username,
                password,
                device = _store.Device(),
            });
            await ApplyAuthAsync(result);
        }
        finally
        {
            IsBusy = false;
        }
    }

    public async Task RegisterAsync(string username, string password, string displayName)
    {
        IsBusy = true;
        Error = null;
        try
        {
            var result = await Core.SendAsync<AuthResult>("auth.register", new
            {
                baseUrl = NormalizedServer(),
                username,
                password,
                displayName,
                device = _store.Device(),
            });
            await ApplyAuthAsync(result);
        }
        finally
        {
            IsBusy = false;
        }
    }

    private async Task ApplyAuthAsync(AuthResult result)
    {
        _session = result.Session;
        _store.SaveSession(result.Session);
        _store.SaveServerUrl(NormalizedServer());
        ServerUrl = result.Session.BaseUrl;

        Conversations.Clear();
        foreach (var conversation in result.Conversations.OrderByDescending(LastActivity))
        {
            conversation.Refresh(Me);
            Conversations.Add(conversation);
        }

        Phase = AppPhase.Ready;
        OnPropertyChanged(nameof(CurrentUser));
        OnPropertyChanged(nameof(Me));

        if (Conversations.Count > 0)
        {
            await SelectConversationAsync(Conversations[0]);
        }
    }

    public async Task SignOutAsync()
    {
        try
        {
            if (_core is not null) await _core.SendAsync("auth.logout", new { });
        }
        catch
        {
            // Signing out locally still works when the network is gone.
        }
        _store.ClearSession();
        _session = null;
        SelectedConversation = null;
        Messages.Clear();
        Conversations.Clear();
        People.Clear();
        SearchHits.Clear();
        Draft = "";
        HasMore = false;
        RealtimeConnected = false;
        TypingText = "";
        Archive = null;
        Phase = AppPhase.SignedOut;
        OnPropertyChanged(nameof(CurrentUser));
        OnPropertyChanged(nameof(Me));
    }

    public async Task<CallDto> StartCallAsync(string mode)
    {
        var conversation = SelectedConversation
            ?? throw new InvalidOperationException("Pick a conversation first.");
        var call = await Core.SendAsync<CallDto>("call.start", new
        {
            conversationId = conversation.Id,
            mode,
        });
        if (call.Provider != "sfu")
        {
            try { await Core.SendAsync("call.end", new { id = call.Id }); } catch { /* best effort */ }
            throw new InvalidOperationException("Calling is not configured on this server.");
        }
        IncomingCall = null;
        ActiveCall = call;
        CallStatus = "Ringing…";
        return call;
    }

    public async Task<CallDto> AcceptCallAsync(string id)
    {
        var call = await Core.SendAsync<CallDto>("call.accept", new { id });
        IncomingCall = null;
        ActiveCall = call;
        CallStatus = "Connecting…";
        return call;
    }

    public async Task RejectCallAsync(string id)
    {
        await Core.SendAsync("call.reject", new { id });
        if (IncomingCall?.Id == id) IncomingCall = null;
    }

    public async Task EndCallAsync(string id)
    {
        try { await Core.SendAsync("call.end", new { id }); }
        finally
        {
            if (ActiveCall?.Id == id) ActiveCall = null;
            if (IncomingCall?.Id == id) IncomingCall = null;
            CallStatus = "";
        }
    }

    public async Task LeaveCallAsync(string id)
    {
        try { await Core.SendAsync("call.leave", new { id }); }
        catch { /* leaving locally still closes the media window */ }
        if (ActiveCall?.Id == id) ActiveCall = null;
        if (IncomingCall?.Id == id) IncomingCall = null;
        CallStatus = "";
    }

    public Task<CallToken> CallTokenAsync(string id) =>
        Core.SendAsync<CallToken>("call.token", new { id });

    public Task SendCallSignalAsync(string callId, JsonElement data) =>
        Core.SendAsync("realtime.send", new
        {
            frame = new
            {
                t = "call.signal",
                callId,
                to = "sfu",
                data,
            },
        });

    public async Task SelectConversationAsync(Conversation conversation)
    {
        if (_session is null) return;
        SelectedConversation = conversation;
        Messages.Clear();
        HasMore = false;
        TypingText = "";
        Draft = "";

        try
        {
            var result = await Core.SendAsync<OpenResult>("chat.open", new
            {
                conversationId = conversation.Id,
                limit = 60,
            });
            if (SelectedConversation?.Id != conversation.Id) return;
            if (result.Conversation is not null)
            {
                CopyConversation(conversation, result.Conversation);
                conversation.Refresh(Me);
            }
            foreach (var message in result.Messages.OrderBy(Sequence))
            {
                AddMessageView(message, conversation);
            }
            HasMore = result.HasMore;
            await MarkReadAsync(conversation);
        }
        catch (Exception error)
        {
            Error = error.Message;
        }
    }

    public async Task LoadOlderAsync()
    {
        if (SelectedConversation is null || !HasMore || Messages.Count == 0) return;
        var conversation = SelectedConversation;
        try
        {
            var page = await Core.SendAsync<MessagePage>("chat.older", new
            {
                conversationId = conversation.Id,
                before = Messages[0].Message.Seq,
                limit = 60,
            });
            if (SelectedConversation?.Id != conversation.Id) return;
            var older = page.Messages.OrderBy(Sequence).Select(message => new MessageView(message, conversation, Me)).ToList();
            for (var index = older.Count - 1; index >= 0; index--)
            {
                Messages.Insert(0, older[index]);
                _ = HydrateAsync(older[index]);
            }
            HasMore = page.HasMore;
        }
        catch (Exception error)
        {
            Error = error.Message;
        }
    }

    public async Task SendDraftAsync()
    {
        var conversation = SelectedConversation;
        var text = Draft.Trim();
        if (conversation is null || text.Length == 0) return;
        Draft = "";
        try
        {
            var message = await Core.SendAsync<Message>("message.send", new
            {
                clientId = Guid.NewGuid().ToString(),
                conversationId = conversation.Id,
                type = "text",
                body = new { text },
            });
            if (SelectedConversation?.Id == conversation.Id) AddMessage(message, conversation);
            await MarkReadAsync(conversation);
        }
        catch (Exception error)
        {
            Draft = text;
            Error = error.Message;
        }
    }

    public async Task<bool> SendAttachmentAsync(string path, string kind, string caption = "")
    {
        var conversation = SelectedConversation;
        if (conversation is null) return false;
        // Photos are downscaled to 1600 px and re-encoded before upload; the
        // temporary copy is removed once Telegram has the file.
        var uploadPath = kind == "image" ? PrepareImage(path) : path;
        try
        {
            var message = await Core.SendAsync<Message>("message.upload", new
            {
                conversationId = conversation.Id,
                path = uploadPath,
                filename = Path.GetFileName(uploadPath),
                mime = MimeFor(uploadPath),
                kind,
                caption = caption.Trim(),
                clientId = Guid.NewGuid().ToString(),
            });
            if (SelectedConversation?.Id == conversation.Id) AddMessage(message, conversation);
            await MarkReadAsync(conversation);
            return true;
        }
        catch (Exception error)
        {
            Error = error.Message;
            return false;
        }
        finally
        {
            if (!string.Equals(uploadPath, path, StringComparison.Ordinal))
            {
                try { File.Delete(uploadPath); } catch { /* best effort */ }
            }
        }
    }

    /// <summary>
    /// Shrinks a photo before upload. GIFs keep their animation, PNGs keep
    /// transparency (re-encoded as PNG), and any failure uploads the original.
    /// </summary>
    private static string PrepareImage(string path)
    {
        try
        {
            var info = new FileInfo(path);
            if (!info.Exists || info.Length <= 400 * 1024) return path;
            var extension = Path.GetExtension(path).ToLowerInvariant();
            if (extension is ".gif") return path;
            using var input = File.OpenRead(path);
            var decoder = BitmapDecoder.Create(input, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
            if (decoder.Frames.Count != 1) return path;
            var frame = decoder.Frames[0];
            var longest = Math.Max(frame.PixelWidth, frame.PixelHeight);
            BitmapSource source = frame;
            if (longest > 1600)
            {
                var scale = 1600.0 / longest;
                source = new TransformedBitmap(frame, new ScaleTransform(scale, scale));
            }
            var keepAlpha = extension is ".png";
            BitmapEncoder encoder = keepAlpha
                ? new PngBitmapEncoder()
                : new JpegBitmapEncoder { QualityLevel = 82 };
            encoder.Frames.Add(BitmapFrame.Create(source));
            var target = Path.Combine(
                Path.GetTempPath(),
                Guid.NewGuid().ToString("N") + (keepAlpha ? ".png" : ".jpg"));
            using (var output = File.Create(target)) encoder.Save(output);
            if (new FileInfo(target).Length >= info.Length)
            {
                File.Delete(target);
                return path;
            }
            return target;
        }
        catch
        {
            return path;
        }
    }

    public async Task UploadAvatarAsync(string path)
    {
        try
        {
            var user = await Core.SendAsync<User>("profile.avatar", new
            {
                path,
                filename = Path.GetFileName(path),
                mime = MimeFor(path),
            });
            if (_session is not null)
            {
                _session.User = user;
                _store.SaveSession(_session);
                OnPropertyChanged(nameof(CurrentUser));
            }
            foreach (var conversation in Conversations)
            {
                var member = conversation.Members.FirstOrDefault(item => item.Id == user.Id);
                if (member is not null) member.AvatarUrl = user.AvatarUrl;
            }
        }
        catch (Exception error)
        {
            Error = error.Message;
        }
    }

    public async Task DeleteMessageAsync(MessageView view)
    {
        if (!view.IsMine) return;
        var conversation = SelectedConversation;
        if (conversation is null) return;
        try
        {
            var message = await Core.SendAsync<Message>("message.delete", new { id = view.Message.Id });
            if (SelectedConversation?.Id != conversation.Id) return;
            var index = Messages.IndexOf(view);
            if (index >= 0) Messages[index] = new MessageView(message, conversation, Me);
        }
        catch (Exception error)
        {
            Error = error.Message;
        }
    }

    public async Task SearchAsync(string query)
    {
        var term = query.Trim();
        People.Clear();
        SearchHits.Clear();
        if (term.Length < 2 || _session is null) return;
        try
        {
            var people = await Core.SendAsync<List<User>>("users.search", new { query = term });
            foreach (var user in people.Where(user => user.Id != Me)) People.Add(user);
            var hits = await Core.SendAsync<List<SearchHit>>("search.messages", new { query = term });
            foreach (var hit in hits.Where(hit => Conversations.Any(item => item.Id == hit.ConversationId)))
            {
                SearchHits.Add(hit);
            }
        }
        catch (Exception error)
        {
            Error = error.Message;
        }
    }

    public async Task StartDirectAsync(User user)
    {
        try
        {
            var conversation = await Core.SendAsync<Conversation>("chat.createDirect", new { userId = user.Id });
            conversation.Refresh(Me);
            var existing = Conversations.FirstOrDefault(item => item.Id == conversation.Id);
            if (existing is null)
            {
                Conversations.Insert(0, conversation);
                await SelectConversationAsync(conversation);
            }
            else
            {
                await SelectConversationAsync(existing);
            }
        }
        catch (Exception error)
        {
            Error = error.Message;
        }
    }

    public async Task LoadArchiveAsync()
    {
        if (_session is null) return;
        try
        {
            Archive = await Core.SendAsync<ArchiveStatus>("archive.status", new { });
        }
        catch (Exception error)
        {
            Error = error.Message;
        }
    }

    public void ClearError() => Error = null;

    private void AddMessage(Message message, Conversation conversation)
    {
        var existing = Messages.FirstOrDefault(view =>
            view.Id == message.Id ||
            (message.ClientId is not null && view.Message.ClientId == message.ClientId));
        if (existing is not null) return;
        AddMessageView(message, conversation);
        conversation.LastMessage = message;
        conversation.LatestSeq = message.Seq;
        if (SelectedConversation?.Id != conversation.Id && message.SenderId != Me)
        {
            conversation.UnreadCount++;
        }
        conversation.Refresh(Me);
    }

    private void AddMessageView(Message message, Conversation conversation)
    {
        var view = new MessageView(message, conversation, Me);
        var index = Messages.Count;
        for (var cursor = 0; cursor < Messages.Count; cursor++)
        {
            if (Sequence(message) < Sequence(Messages[cursor].Message))
            {
                index = cursor;
                break;
            }
        }
        Messages.Insert(index, view);
        _ = HydrateAsync(view);
    }

    private async Task HydrateAsync(MessageView view)
    {
        try
        {
            await view.LoadAttachmentsAsync(Core, _mediaCache);
        }
        catch
        {
            // A missing preview should not interrupt the conversation.
        }
    }

    private async Task MarkReadAsync(Conversation conversation)
    {
        if (conversation.LatestSeq == "0" || conversation.LastReadSeq == conversation.LatestSeq)
        {
            conversation.UnreadCount = 0;
            return;
        }
        try
        {
            await Core.SendAsync("chat.read", new { conversationId = conversation.Id, upToSeq = conversation.LatestSeq });
            conversation.LastReadSeq = conversation.LatestSeq;
            conversation.UnreadCount = 0;
            conversation.Refresh(Me);
        }
        catch
        {
            // Read receipts are best effort.
        }
    }

    private async Task RefreshConversationsAsync()
    {
        if (_session is null) return;
        try
        {
            var list = await Core.SendAsync<List<Conversation>>("chat.list", new { });
            foreach (var conversation in list) conversation.Refresh(Me);
            Conversations.Clear();
            foreach (var conversation in list.OrderByDescending(LastActivity)) Conversations.Add(conversation);
            if (SelectedConversation is not null)
            {
                SelectedConversation = Conversations.FirstOrDefault(item => item.Id == SelectedConversation.Id);
                OnPropertyChanged(nameof(HeaderTitle));
                OnPropertyChanged(nameof(HeaderSubtitle));
            }
        }
        catch
        {
            // Keep the previous list when a refresh fails.
        }
    }

    private void OnCoreEvent(object? sender, string payload)
    {
        var dispatcher = Application.Current?.Dispatcher;
        if (dispatcher is null) return;
        dispatcher.BeginInvoke(new Action(() => _ = HandleEventAsync(payload)));
    }

    private async Task HandleEventAsync(string payload)
    {
        EventEnvelope? envelope;
        try
        {
            envelope = JsonSerializer.Deserialize<EventEnvelope>(payload, Json.Options);
        }
        catch
        {
            return;
        }
        if (envelope is null) return;

        switch (envelope.Event)
        {
            case "message.new":
            case "message.ack":
                {
                    var message = Deserialize<MessageFrame>(envelope.Data)?.Payload;
                    if (message is null) return;
                    var conversation = Conversations.FirstOrDefault(item => item.Id == message.ConversationId);
                    if (conversation is null)
                    {
                        await RefreshConversationsAsync();
                        return;
                    }
                    if (SelectedConversation?.Id == conversation.Id)
                    {
                        AddMessage(message, conversation);
                        await MarkReadAsync(conversation);
                    }
                    else
                    {
                        conversation.LastMessage = message;
                        conversation.LatestSeq = message.Seq;
                        if (message.SenderId != Me) conversation.UnreadCount++;
                        conversation.Refresh(Me);
                    }
                    break;
                }
            case "message.updated":
                {
                    var message = Deserialize<MessageFrame>(envelope.Data)?.Payload;
                    if (message is null) return;
                    var index = -1;
                    for (var cursor = 0; cursor < Messages.Count; cursor++)
                    {
                        if (Messages[cursor].Id == message.Id) { index = cursor; break; }
                    }
                    if (index >= 0 && SelectedConversation is not null)
                    {
                        Messages[index] = new MessageView(message, SelectedConversation, Me);
                    }
                    break;
                }
            case "typing":
                {
                    var data = Deserialize<TypingEvent>(envelope.Data);
                    if (data is null || data.ConversationId != SelectedConversation?.Id) return;
                    if (data.State == "start")
                    {
                        TypingText = "typing…";
                        _typingTimer.Stop();
                        _typingTimer.Start();
                    }
                    else
                    {
                        TypingText = "";
                        _typingTimer.Stop();
                    }
                    break;
                }
            case "profile.updated":
                {
                    var user = Deserialize<ProfileFrame>(envelope.Data)?.User;
                    if (user is null) return;
                    if (_session is { } session && session.User.Id == user.Id)
                    {
                        session.User = user;
                        _store.SaveSession(session);
                        OnPropertyChanged(nameof(CurrentUser));
                        OnPropertyChanged(nameof(Me));
                    }
                    foreach (var conversation in Conversations)
                    {
                        var index = conversation.Members.FindIndex(member => member.Id == user.Id);
                        if (index < 0) continue;
                        conversation.Members[index] = user;
                        conversation.Refresh(Me);
                        OnPropertyChanged(nameof(Conversations));
                    }
                    break;
                }
            case "session.updated":
                {
                    var session = Deserialize<ServerSession>(envelope.Data);
                    if (session is null) return;
                    _session = session;
                    _store.SaveSession(session);
                    OnPropertyChanged(nameof(CurrentUser));
                    OnPropertyChanged(nameof(Me));
                    break;
                }
            case "session.expired":
                _store.ClearSession();
                _session = null;
                SelectedConversation = null;
                Messages.Clear();
                Conversations.Clear();
                People.Clear();
                SearchHits.Clear();
                Draft = "";
                HasMore = false;
                RealtimeConnected = false;
                TypingText = "";
                Archive = null;
                Phase = AppPhase.SignedOut;
                OnPropertyChanged(nameof(CurrentUser));
                OnPropertyChanged(nameof(Me));
                break;
            case "call.ring":
                {
                    var call = Deserialize<CallEventFrame>(envelope.Data)?.Call;
                    if (call is null || call.InitiatorId == Me || call.Status != "ringing") return;
                    IncomingCall = call;
                    break;
                }
            case "call.state":
                {
                    var call = Deserialize<CallEventFrame>(envelope.Data)?.Call;
                    if (call is null) return;
                    if (call.Status is "active" or "ringing")
                    {
                        if (ActiveCall?.Id == call.Id) ActiveCall = call;
                        if (IncomingCall?.Id == call.Id && call.Status == "active") IncomingCall = null;
                    }
                    else if (call.Status is "ended" or "declined" or "missed")
                    {
                        if (IncomingCall?.Id == call.Id) IncomingCall = null;
                        if (ActiveCall?.Id == call.Id)
                        {
                            ActiveCall = null;
                            CallStatus = call.Status == "ended" ? "Call ended" : "Call declined";
                        }
                    }
                    break;
                }
            case "call.signal":
                {
                    var signal = Deserialize<CallSignalFrame>(envelope.Data);
                    if (signal is null) return;
                    if (ActiveCall?.Id == signal.CallId)
                    {
                        CallSignalReceived?.Invoke(signal);
                    }
                    break;
                }
            case "realtime.connected":
                RealtimeConnected = true;
                await RefreshConversationsAsync();
                break;
            case "realtime.disconnected":
                RealtimeConnected = false;
                break;
            case "realtime.error":
                RealtimeConnected = false;
                break;
        }
    }

    private static T? Deserialize<T>(JsonElement element)
    {
        try { return element.Deserialize<T>(Json.Options); }
        catch { return default; }
    }

    private static void CopyConversation(Conversation target, Conversation source)
    {
        target.Title = source.Title;
        target.AvatarUrl = source.AvatarUrl;
        target.Members = source.Members;
        target.LastMessage = source.LastMessage;
        target.UnreadCount = source.UnreadCount;
        target.LastReadSeq = source.LastReadSeq;
        target.LatestSeq = source.LatestSeq;
        target.RetentionDays = source.RetentionDays;
    }

    private static long Sequence(Message message) =>
        long.TryParse(message.Seq, out var value) ? value : 0;

    private static DateTimeOffset LastActivity(Conversation conversation) =>
        DateTimeOffset.TryParse(conversation.LastMessage?.CreatedAt ?? conversation.CreatedAt, out var value)
            ? value
            : DateTimeOffset.MinValue;

    private static string MimeFor(string path)
    {
        return Path.GetExtension(path).ToLowerInvariant() switch
        {
            ".png" => "image/png",
            ".jpg" or ".jpeg" => "image/jpeg",
            ".gif" => "image/gif",
            ".webp" => "image/webp",
            ".mp4" => "video/mp4",
            ".mov" => "video/quicktime",
            ".webm" => "video/webm",
            ".mp3" => "audio/mpeg",
            ".m4a" => "audio/mp4",
            ".wav" => "audio/wav",
            ".pdf" => "application/pdf",
            _ => "application/octet-stream",
        };
    }

    private string NormalizedServer()
    {
        var value = ServerUrl.Trim();
        if (!value.StartsWith("http://", StringComparison.OrdinalIgnoreCase) &&
            !value.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
        {
            value = "https://" + value;
        }
        return value.TrimEnd('/');
    }

    public void Dispose()
    {
        if (_core is not null)
        {
            _core.EventReceived -= OnCoreEvent;
            _core.Dispose();
            _core = null;
        }
    }

    private sealed class EventEnvelope
    {
        [JsonPropertyName("event")] public string Event { get; set; } = "";
        [JsonPropertyName("data")] public JsonElement Data { get; set; }
    }

    private sealed class MessageFrame
    {
        [JsonPropertyName("message")] public Message? Payload { get; set; }
    }

    private sealed class TypingEvent
    {
        [JsonPropertyName("conversationId")] public string ConversationId { get; set; } = "";
        [JsonPropertyName("state")] public string State { get; set; } = "";
    }
}
