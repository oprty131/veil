using System.Collections.Specialized;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using Veil.Windows.Core;

namespace Veil.Windows.Views;

public partial class ChatView : UserControl
{
    private bool _syncingSelection;
    private bool _loadingOlder;
    private string? _pendingPath;
    private string _pendingKind = "file";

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
        var dialog = new OpenFileDialog
        {
            Title = "Share something with your conversation",
            Filter = "All files|*.*|Images|*.png;*.jpg;*.jpeg;*.gif;*.webp|Videos|*.mp4;*.mov;*.webm",
            Multiselect = false,
        };
        if (dialog.ShowDialog(Window.GetWindow(this)) != true) return;
        StagePending(dialog.FileName);
    }

    private void StagePending(string path)
    {
        _pendingPath = path;
        _pendingKind = KindFor(path);
        PendingName.Text = Path.GetFileName(path);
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
        OpenAttachment(attachment);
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
    private void Search_Click(object sender, RoutedEventArgs e) => OpenSearch();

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
