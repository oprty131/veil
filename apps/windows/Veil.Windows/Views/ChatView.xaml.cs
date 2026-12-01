using System.Collections.Specialized;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using NAudio.Wave;
using Veil.Windows.Core;

namespace Veil.Windows.Views;

public partial class ChatView : UserControl
{
    private bool _syncingSelection;
    private bool _loadingOlder;
    private string? _pendingPath;
    private string _pendingKind = "file";
    private WaveInEvent? _waveIn;
    private WaveFileWriter? _waveWriter;
    private string? _voicePath;
    private bool _recording;
    private WaveOutEvent? _voiceOut;
    private AudioFileReader? _voiceReader;
    private System.Windows.Threading.DispatcherTimer? _voiceTimer;
    private bool _updatingVoiceSlider;

    public ChatView(AppModel model)
    {
        InitializeComponent();
        DataContext = model;
        Loaded += OnLoaded;
        Unloaded += OnUnloaded;
    }

    private AppModel Model => (AppModel)DataContext;

    private void OnLoaded(object sender, RoutedEventArgs e)
    {
        Model.Messages.CollectionChanged += Messages_CollectionChanged;
        Model.Conversations.CollectionChanged += Conversations_CollectionChanged;
        Model.PropertyChanged += Model_PropertyChanged;
        SyncSelection();
        UpdatePanels();
        Dispatcher.BeginInvoke(new Action(() => DraftBox.Focus()));
    }

    private void OnUnloaded(object sender, RoutedEventArgs e)
    {
        StopVoice(discard: true);
        CloseVoicePreview(delete: true);
        Model.Messages.CollectionChanged -= Messages_CollectionChanged;
        Model.Conversations.CollectionChanged -= Conversations_CollectionChanged;
        Model.PropertyChanged -= Model_PropertyChanged;
    }

    private void Model_PropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(AppModel.SelectedConversation) or nameof(AppModel.HasSelection))
        {
            SyncSelection();
            UpdatePanels();
        }
        if (e.PropertyName == nameof(AppModel.Conversations)) UpdatePanels();
    }

    private void UpdatePanels()
    {
        var hasSelection = Model.SelectedConversation is not null;
        ChatPanel.Visibility = hasSelection ? Visibility.Visible : Visibility.Collapsed;
        EmptyPanel.Visibility = hasSelection ? Visibility.Collapsed : Visibility.Visible;
        NoConversations.Visibility = Model.Conversations.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void SyncSelection()
    {
        _syncingSelection = true;
        ConversationList.SelectedItem = Model.SelectedConversation;
        _syncingSelection = false;
    }

    private async void ConversationList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_syncingSelection) return;
        if (ConversationList.SelectedItem is Conversation conversation)
        {
            await Model.SelectConversationAsync(conversation);
            UpdatePanels();
            _ = Dispatcher.BeginInvoke(new Action(() => DraftBox.Focus()));
        }
    }

    private void Conversations_CollectionChanged(object? sender, NotifyCollectionChangedEventArgs e)
    {
        UpdatePanels();
    }

    private void Messages_CollectionChanged(object? sender, NotifyCollectionChangedEventArgs e)
    {
        if (_loadingOlder) return;
        if (e.Action == NotifyCollectionChangedAction.Add && e.NewItems is not null)
        {
            _ = Dispatcher.BeginInvoke(new Action(() => MessagesScroll.ScrollToEnd()), System.Windows.Threading.DispatcherPriority.Background);
        }
    }

    private async void AudioCall_Click(object sender, RoutedEventArgs e) => await StartCallAsync("audio");

    private async void VideoCall_Click(object sender, RoutedEventArgs e) => await StartCallAsync("video");

    private async Task StartCallAsync(string mode)
    {
        try
        {
            var call = await Model.StartCallAsync(mode);
            var window = new CallWindow(Model, call) { Owner = Window.GetWindow(this) };
            window.Show();
        }
        catch (Exception error)
        {
            MessageBox.Show(Window.GetWindow(this), error.Message, "Veil call", MessageBoxButton.OK, MessageBoxImage.Warning);
        }
    }

    private async void Voice_Click(object sender, RoutedEventArgs e)
    {
        if (_recording)
        {
            await StopVoiceAndSendAsync();
            return;
        }
        try
        {
            _voicePath = Path.Combine(Path.GetTempPath(), $"veil-voice-{Guid.NewGuid()}.wav");
            _waveWriter = new WaveFileWriter(_voicePath, new WaveFormat(44_100, 1));
            _waveIn = new WaveInEvent { WaveFormat = _waveWriter.WaveFormat, BufferMilliseconds = 100 };
            _waveIn.DataAvailable += (_, args) =>
            {
                try { _waveWriter?.Write(args.Buffer, 0, args.BytesRecorded); }
                catch { /* stop will clean up */ }
            };
            _waveIn.StartRecording();
            _recording = true;
            VoiceButton.Content = "■";
            VoiceButton.ToolTip = "Send voice message";
        }
        catch (Exception error)
        {
            StopVoice(discard: true);
            MessageBox.Show(Window.GetWindow(this), error.Message, "Voice message", MessageBoxButton.OK, MessageBoxImage.Warning);
        }
    }

    private async Task StopVoiceAndSendAsync()
    {
        var path = _voicePath;
        StopVoice(discard: false);
        if (path is null || !File.Exists(path)) return;
        ShowVoicePreview(path);
    }

    private void ShowVoicePreview(string path)
    {
        CloseVoicePreview(delete: false);
        _voicePath = path;
        _voiceReader = new AudioFileReader(path);
        _voiceOut = new WaveOutEvent();
        _voiceOut.Init(_voiceReader);
        VoiceSlider.Maximum = Math.Max(_voiceReader.TotalTime.TotalSeconds, 0.1);
        VoiceSlider.Value = 0;
        VoiceTime.Text = $"0:00 / {_voiceReader.TotalTime:mm\\:ss}";
        VoicePanel.Visibility = Visibility.Visible;
        VoicePlayButton.Content = "▶";
        _voiceTimer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(150) };
        _voiceTimer.Tick += (_, _) =>
        {
            if (_voiceReader is null) return;
            _updatingVoiceSlider = true;
            VoiceSlider.Value = _voiceReader.CurrentTime.TotalSeconds;
            _updatingVoiceSlider = false;
            VoiceTime.Text = $"{_voiceReader.CurrentTime:mm\\:ss} / {_voiceReader.TotalTime:mm\\:ss}";
        };
        _voiceTimer.Start();
    }

    private void VoicePreview_Click(object sender, RoutedEventArgs e)
    {
        if (_voiceOut is null) return;
        if (_voiceOut.PlaybackState == PlaybackState.Playing)
        {
            _voiceOut.Pause();
            VoicePlayButton.Content = "▶";
        }
        else
        {
            if (_voiceReader is not null && _voiceReader.CurrentTime >= _voiceReader.TotalTime - TimeSpan.FromMilliseconds(100))
                _voiceReader.CurrentTime = TimeSpan.Zero;
            _voiceOut.Play();
            VoicePlayButton.Content = "❚❚";
        }
    }

    private void VoiceSlider_ValueChanged(object sender, RoutedPropertyChangedEventArgs<double> e)
    {
        if (!_updatingVoiceSlider && _voiceReader is not null)
            _voiceReader.CurrentTime = TimeSpan.FromSeconds(e.NewValue);
    }

    private async void VoiceSend_Click(object sender, RoutedEventArgs e)
    {
        var path = _voicePath;
        CloseVoicePreview(delete: false);
        if (path is null || !File.Exists(path)) return;
        try { await Model.SendAttachmentAsync(path, "audio"); }
        finally { try { File.Delete(path); } catch { /* best effort */ } }
    }

    private void VoiceCancel_Click(object sender, RoutedEventArgs e) => CloseVoicePreview(delete: true);

    private void CloseVoicePreview(bool delete)
    {
        _voiceTimer?.Stop();
        _voiceTimer = null;
        _voiceOut?.Stop();
        _voiceOut?.Dispose();
        _voiceOut = null;
        _voiceReader?.Dispose();
        _voiceReader = null;
        VoiceSlider.Value = 0;
        VoicePanel.Visibility = Visibility.Collapsed;
        VoicePlayButton.Content = "▶";
        if (delete && _voicePath is not null)
        {
            try { File.Delete(_voicePath); } catch { /* best effort */ }
        }
        _voicePath = null;
    }

    private void StopVoice(bool discard)
    {
        _recording = false;
        try { _waveIn?.StopRecording(); } catch { /* already stopped */ }
        _waveIn?.Dispose();
        _waveIn = null;
        _waveWriter?.Dispose();
        _waveWriter = null;
        if (discard && _voicePath is not null)
        {
            try { File.Delete(_voicePath); } catch { /* best effort */ }
        }
        _voicePath = null;
        VoiceButton.Content = "🎙";
        VoiceButton.ToolTip = "Record a voice message";
    }

    private async void Send_Click(object sender, RoutedEventArgs e) => await SendCurrentAsync();

    private async void Draft_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key != Key.Enter || Keyboard.Modifiers.HasFlag(ModifierKeys.Shift)) return;
        e.Handled = true;
        await SendCurrentAsync();
    }

    private async Task SendCurrentAsync()
    {
        // A selected file is staged, not uploaded. It is sent only here, with
        // whatever caption the user typed, matching the Apple and Android apps.
        if (_pendingPath is not null)
        {
            var sent = await Model.SendAttachmentAsync(_pendingPath, _pendingKind, Model.Draft);
            if (sent)
            {
                ClearPending();
                Model.Draft = "";
            }
        }
        else
        {
            await Model.SendDraftAsync();
        }
        DraftBox.Focus();
    }

    private async void LoadOlder_Click(object sender, RoutedEventArgs e)
    {
        _loadingOlder = true;
        try
        {
            await Model.LoadOlderAsync();
        }
        finally
        {
            _loadingOlder = false;
        }
    }

    private void Attach_Click(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu();
        menu.Items.Add(Menu("Photos & videos…", () => PickFile("Images and videos|*.png;*.jpg;*.jpeg;*.gif;*.webp;*.mp4;*.mov;*.webm")));
        menu.Items.Add(Menu("Images…", () => PickFile("Images|*.png;*.jpg;*.jpeg;*.gif;*.webp")));
        menu.Items.Add(Menu("Files…", () => PickFile("All files|*.*")));
        menu.PlacementTarget = sender as UIElement;
        menu.IsOpen = true;
    }

    private static MenuItem Menu(string header, Action action)
    {
        var item = new MenuItem { Header = header };
        item.Click += (_, _) => action();
        return item;
    }

    private void PickFile(string filter)
    {
        var dialog = new OpenFileDialog
        {
            Title = "Share something with your conversation",
            Filter = filter,
            Multiselect = false,
        };
        if (dialog.ShowDialog(Window.GetWindow(this)) != true) return;
        StagePending(dialog.FileName);
    }

    private void StagePending(string path)
    {
        _pendingPath = path;
        _pendingKind = KindFor(path);
        PendingName.Text = _pendingKind == "image" ? "Photo" : _pendingKind == "video" ? "Video" : _pendingKind == "audio" ? "Voice message" : "File";
        PendingMeta.Text = _pendingKind == "image" ? "Photo ready to send"
            : $"{char.ToUpperInvariant(_pendingKind[0])}{_pendingKind[1..]} ready to send";
        PendingPanel.Visibility = Visibility.Visible;
        if (_pendingKind == "image")
        {
            PendingImage.Source = LoadPreview(path);
            PendingImage.Visibility = Visibility.Visible;
            PendingIcon.Visibility = Visibility.Collapsed;
        }
        else
        {
            PendingImage.Source = null;
            PendingImage.Visibility = Visibility.Collapsed;
            PendingIcon.Text = _pendingKind == "video" ? "▶" : "▤";
            PendingIcon.Visibility = Visibility.Visible;
        }
    }

    private static BitmapImage? LoadPreview(string path)
    {
        try
        {
            var image = new BitmapImage();
            image.BeginInit();
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.DecodePixelWidth = 116;
            image.UriSource = new Uri(path, UriKind.Absolute);
            image.EndInit();
            image.Freeze();
            return image;
        }
        catch
        {
            return null;
        }
    }

    private void RemovePending_Click(object sender, RoutedEventArgs e) => ClearPending();

    private void ClearPending()
    {
        _pendingPath = null;
        _pendingKind = "file";
        PendingPanel.Visibility = Visibility.Collapsed;
        PendingImage.Source = null;
        PendingName.Text = "";
        PendingMeta.Text = "";
    }

    private void OpenImage_Click(object sender, MouseButtonEventArgs e)
    {
        if (sender is not FrameworkElement element || element.DataContext is not AttachmentView attachment) return;
        var images = attachment.Parent?.Attachments
            .Where(item => item.IsImage && item.ImageSource is not null)
            .ToList() ?? new List<AttachmentView>();
        if (images.Count > 0)
        {
            new GalleryWindow(images, attachment) { Owner = Window.GetWindow(this) }.ShowDialog();
        }
        else
        {
            OpenAttachment(attachment);
        }
    }

    private void OpenAttachment_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement element || element.DataContext is not AttachmentView attachment) return;
        OpenAttachment(attachment);
    }

    private static void OpenAttachment(AttachmentView attachment)
    {
        if (string.IsNullOrWhiteSpace(attachment.LocalPath) || !File.Exists(attachment.LocalPath))
        {
            MessageBox.Show("The attachment is still downloading.", "Veil", MessageBoxButton.OK, MessageBoxImage.Information);
            return;
        }
        try
        {
            Process.Start(new ProcessStartInfo(attachment.LocalPath) { UseShellExecute = true });
        }
        catch (Exception error)
        {
            MessageBox.Show(error.Message, "Veil", MessageBoxButton.OK, MessageBoxImage.Error);
        }
    }

    private void CopyMessage_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement element && element.DataContext is MessageView view)
        {
            try { Clipboard.SetText(view.Text); }
            catch { /* clipboard may be busy */ }
        }
    }

    private async void DeleteMessage_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement element && element.DataContext is MessageView view)
        {
            await Model.DeleteMessageAsync(view);
        }
    }

    private void NewMessage_Click(object sender, RoutedEventArgs e) => OpenSearch();
    private void Search_Click(object sender, RoutedEventArgs e)
    {
        if (Model.SelectedConversation is not null)
        {
            new DmSearchWindow(Model, JumpToMessage) { Owner = Window.GetWindow(this) }.ShowDialog();
        }
        else
        {
            OpenSearch();
        }
    }

    private void JumpToMessage(MessageView view)
    {
        MessagesList.UpdateLayout();
        if (MessagesList.ItemContainerGenerator.ContainerFromItem(view) is FrameworkElement container)
        {
            container.BringIntoView();
        }
    }

    private void OpenSearch()
    {
        var dialog = new SearchDialog(Model) { Owner = Window.GetWindow(this) };
        dialog.ShowDialog();
    }

    private void Settings_Click(object sender, RoutedEventArgs e)
    {
        var dialog = new SettingsDialog(Model) { Owner = Window.GetWindow(this) };
        dialog.ShowDialog();
    }

    private async void SignOut_Click(object sender, RoutedEventArgs e)
    {
        var answer = MessageBox.Show("Sign out of Veil on this device?", "Veil",
            MessageBoxButton.YesNo, MessageBoxImage.Question);
        if (answer == MessageBoxResult.Yes) await Model.SignOutAsync();
    }

    private static string KindFor(string path)
    {
        var extension = Path.GetExtension(path).ToLowerInvariant();
        return extension switch
        {
            ".png" or ".jpg" or ".jpeg" or ".gif" or ".webp" => "image",
            ".mp4" or ".mov" or ".webm" => "video",
            ".mp3" or ".m4a" or ".wav" => "audio",
            _ => "file",
        };
    }
}
