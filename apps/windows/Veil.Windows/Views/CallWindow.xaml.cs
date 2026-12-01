using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Input;
using Microsoft.Web.WebView2.Core;
using Veil.Windows.Core;

namespace Veil.Windows.Views;

public partial class CallWindow : Window
{
    private readonly AppModel _model;
    private readonly CallDto _call;
    private readonly string _title;
    private readonly List<JsonElement> _pending = new();
    private CallToken? _token;
    private bool _initialized;
    private bool _started;
    private bool _ending;
    private bool _muted;
    private bool _cameraOn;
    private bool _sharing;

    public CallWindow(AppModel model, CallDto call)
    {
        InitializeComponent();
        _model = model;
        _call = call;
        _model.CallSignalReceived += OnSignal;
        _model.ActiveCallChanged += OnActiveCallChanged;
        Loaded += OnLoaded;
        Closing += OnClosing;
        Closed += OnClosed;

        var conversation = model.Conversations.FirstOrDefault(item => item.Id == call.ConversationId);
        _title = conversation?.DisplayTitle ?? "Veil call";
        CallTitle.Text = _title;
        Initials.Text = conversation?.Initials ?? "V";
        OverlayTitle.Text = call.Mode == "video" ? "Starting private video…" : "Starting private call…";
        CameraButton.Visibility = Visibility.Visible;
        _cameraOn = call.Mode == "video";
        CameraButton.Content = _cameraOn ? "Camera off" : "Camera on";
    }

    private async void OnLoaded(object sender, RoutedEventArgs e)
    {
        if (_initialized) return;
        _initialized = true;
        await InitializeAsync();
    }

    private async Task InitializeAsync()
    {
        try
        {
            _token = await _model.CallTokenAsync(_call.Id);
            if (string.IsNullOrWhiteSpace(_token.Url))
            {
                throw new InvalidOperationException("The media server is not configured.");
            }

            var userData = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Veil", "WebView2");
            Directory.CreateDirectory(userData);

            var options = new CoreWebView2EnvironmentOptions("--autoplay-policy=no-user-gesture-required");
            var environment = await CoreWebView2Environment.CreateAsync(null, userData, options);
            await Browser.EnsureCoreWebView2Async(environment);

            var core = Browser.CoreWebView2;
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.PermissionRequested += (_, args) =>
            {
                if (args.PermissionKind is CoreWebView2PermissionKind.Camera or CoreWebView2PermissionKind.Microphone)
                {
                    args.State = CoreWebView2PermissionState.Allow;
                }
            };
            core.WebMessageReceived += OnWebMessage;
            core.SetVirtualHostNameToFolderMapping(
                "veil.local",
                Path.Combine(AppContext.BaseDirectory, "Assets"),
                CoreWebView2HostResourceAccessKind.Allow);
            core.NavigationCompleted += (_, _) => _ = SendStartAsync();
            Browser.Source = new Uri("https://veil.local/CallPage.html");
        }
        catch (Exception error)
        {
            OverlayTitle.Text = "Call media could not start";
            OverlayText.Text = error.Message;
        }
    }

    private async Task SendStartAsync()
    {
        if (_started || _token is null) return;
        _started = true;
        Overlay.Visibility = Visibility.Collapsed;
        CallSubtitle.Text = "Connecting…";
        try
        {
            var json = JsonSerializer.Serialize(new
            {
                callId = _call.Id,
                mode = _call.Mode,
                title = _title,
                url = _token.Url,
                iceServers = _token.IceServers,
            }, Json.Options);
            await Browser.ExecuteScriptAsync($"window.veilStart({json})");
            foreach (var signal in _pending) await DeliverAsync(signal);
            _pending.Clear();
        }
        catch (Exception error)
        {
            CallSubtitle.Text = error.Message;
        }
    }

    private void OnWebMessage(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        try
        {
            using var document = JsonDocument.Parse(e.WebMessageAsJson);
            var root = document.RootElement;
            if (!root.TryGetProperty("kind", out var kind)) return;
            switch (kind.GetString())
            {
                case "ready":
                    _ = SendStartAsync();
                    break;
                case "signal":
                    if (root.TryGetProperty("data", out var data))
                    {
                        _ = _model.SendCallSignalAsync(_call.Id, data.Clone());
                    }
                    break;
                case "status":
                    if (root.TryGetProperty("text", out var text))
                    {
                        var value = text.GetString() ?? "";
                        Dispatcher.BeginInvoke(new Action(() => CallSubtitle.Text = value));
                    }
                    break;
                case "error":
                    if (root.TryGetProperty("text", out var message))
                    {
                        Dispatcher.BeginInvoke(new Action(() =>
                        {
                            Overlay.Visibility = Visibility.Visible;
                            OverlayTitle.Text = "Media unavailable";
                            OverlayText.Text = message.GetString() ?? "The camera or microphone could not start.";
                        }));
                    }
                    break;
            }
        }
        catch
        {
            // Ignore malformed page messages; the page is local and trusted.
        }
    }

    private void OnSignal(CallSignalFrame frame)
    {
        if (frame.CallId != _call.Id) return;
        Dispatcher.BeginInvoke(new Action(() => _ = DeliverSignalAsync(frame.Data.Clone())));
    }

    private async Task DeliverSignalAsync(JsonElement data)
    {
        if (!_started)
        {
            if (_pending.Count < 40) _pending.Add(data);
            return;
        }
        await DeliverAsync(data);
    }

    private async Task DeliverAsync(JsonElement data)
    {
        if (!_started) return;
        try
        {
            var json = JsonSerializer.Serialize(data, Json.Options);
            await Browser.ExecuteScriptAsync($"window.veilSignal({json})");
        }
        catch
        {
            // A closed WebView means the call window is already going away.
        }
    }

    private void OnActiveCallChanged(CallDto? call)
    {
        if (call is not null && call.Id == _call.Id) return;
        Dispatcher.BeginInvoke(new Action(() =>
        {
            if (IsVisible) Close();
        }));
    }

    private async Task EndCallAsync()
    {
        if (_ending) return;
        _ending = true;
        try { await _model.EndCallAsync(_call.Id); }
        catch { /* closing locally is still the right outcome */ }
        Close();
    }

    private void OnClosing(object? sender, System.ComponentModel.CancelEventArgs e)
    {
        if (_ending) return;
        _ending = true;
        _ = _model.LeaveCallAsync(_call.Id);
    }

    private void OnClosed(object? sender, EventArgs e)
    {
        _model.CallSignalReceived -= OnSignal;
        _model.ActiveCallChanged -= OnActiveCallChanged;
        Browser.Dispose();
    }

    private void Header_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.ButtonState == MouseButtonState.Pressed) DragMove();
    }

    private void Close_Click(object sender, RoutedEventArgs e) => _ = EndCallAsync();

    private void End_Click(object sender, RoutedEventArgs e) => _ = EndCallAsync();

    private void Mute_Click(object sender, RoutedEventArgs e)
    {
        _muted = !_muted;
        MuteButton.Content = _muted ? "Unmute" : "Mute";
        _ = Browser.ExecuteScriptAsync("window.veilMute()").ContinueWith(_ => { });
    }

    private void Camera_Click(object sender, RoutedEventArgs e)
    {
        _cameraOn = !_cameraOn;
        CameraButton.Content = _cameraOn ? "Camera off" : "Camera on";
        _ = Browser.ExecuteScriptAsync("window.veilCamera()").ContinueWith(_ => { });
    }

    private void Screen_Click(object sender, RoutedEventArgs e)
    {
        _sharing = !_sharing;
        ScreenButton.Content = _sharing ? "Stop share" : "Share screen";
        _ = Browser.ExecuteScriptAsync("window.veilScreen()").ContinueWith(_ => { });
    }
}
