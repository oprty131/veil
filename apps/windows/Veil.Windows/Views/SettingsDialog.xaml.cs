using System.Windows;
using System.Windows.Input;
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

    private async void SignOut_Click(object sender, RoutedEventArgs e)
    {
        var answer = MessageBox.Show("Sign out of Veil on this device?", "Veil",
            MessageBoxButton.YesNo, MessageBoxImage.Question);
        if (answer != MessageBoxResult.Yes) return;
        await _model.SignOutAsync();
        Close();
    }


}
