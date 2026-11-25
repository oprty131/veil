using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using Microsoft.Win32;
using Veil.Windows.Core;

namespace Veil.Windows.Views;

public partial class SettingsDialog : Window
{
    private readonly AppModel _model;

    public SettingsDialog(AppModel model)
    {
        InitializeComponent();
        _model = model;
        DataContext = model;
        DisplayNameText.Text = model.CurrentUser?.DisplayName ?? "";
        UsernameText.Text = model.CurrentUser is null ? "" : "@" + model.CurrentUser.Username;
        InitialsText.Text = model.CurrentUser?.Initials ?? "?";
        DeviceText.Text = model.Session?.DeviceId ?? "This Windows device";
        Loaded += async (_, _) =>
        {
            await _model.LoadArchiveAsync();
            RenderArchive();
        };
    }

    private void Header_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.ButtonState == MouseButtonState.Pressed) DragMove();
    }

    private void Close_Click(object sender, RoutedEventArgs e) => Close();

    private async void Avatar_Click(object sender, RoutedEventArgs e)
    {
        var dialog = new OpenFileDialog
        {
            Title = "Choose a profile photo",
            Filter = "Images|*.png;*.jpg;*.jpeg;*.webp;*.gif",
            CheckFileExists = true,
        };
        if (dialog.ShowDialog(this) == true)
        {
            await _model.UploadAvatarAsync(dialog.FileName);
        }
    }

    private async void Refresh_Click(object sender, RoutedEventArgs e)
    {
        RefreshButton.IsEnabled = false;
        await _model.LoadArchiveAsync();
        RenderArchive();
        RefreshButton.IsEnabled = true;
    }

    private void RenderArchive()
    {
        var status = _model.Archive;
        if (status is null)
        {
            TelegramState.Text = "Unavailable";
            TelegramState.Foreground = (Brush)FindResource("DangerBrush");
            RetentionText.Text = "Archive status is not available right now.";
            return;
        }

        TelegramState.Text = status.TelegramConfigured ? "Connected" : "Not configured";
        TelegramState.Foreground = (Brush)FindResource(status.TelegramConfigured ? "MintBrush" : "MutedBrush");
        RetentionText.Text = $"Messages archive after {status.ArchiveAfterDays} days.";
        SegmentsText.Text = $"{status.Segments} cold segment{(status.Segments == 1 ? "" : "s")} · {FormatBytes(status.SegmentBytes)} each.";
        AttachmentsText.Text = status.ArchivedAttachments == 0
            ? "No attachments archived yet."
            : $"{status.ArchivedAttachments} attachments · {FormatBytes(status.ArchivedAttachmentBytes)} archived.";
    }

    private async void SignOut_Click(object sender, RoutedEventArgs e)
    {
        var answer = MessageBox.Show("Sign out of Veil on this device?", "Veil",
            MessageBoxButton.YesNo, MessageBoxImage.Question);
        if (answer != MessageBoxResult.Yes) return;
        await _model.SignOutAsync();
        Close();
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
