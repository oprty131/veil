using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Veil.Windows.Core;

namespace Veil.Windows.Views;

public partial class AuthView : UserControl
{
    private bool _signUp;

    public AuthView(AppModel model)
    {
        InitializeComponent();
        DataContext = model;
        ServerBox.Text = model.ServerUrl;
        Loaded += (_, _) => UsernameBox.Focus();
    }

    private AppModel Model => (AppModel)DataContext;

    private void SignInTab_Click(object sender, RoutedEventArgs e) => SetMode(false);
    private void SignUpTab_Click(object sender, RoutedEventArgs e) => SetMode(true);

    private void SetMode(bool signUp)
    {
        _signUp = signUp;
        DisplayNamePanel.Visibility = signUp ? Visibility.Visible : Visibility.Collapsed;
        SubmitButton.Content = signUp ? "Create my account" : "Enter Veil";
        SubtitleText.Text = signUp
            ? "A quiet home for the conversations that matter."
            : "Welcome back. Your space is exactly as you left it.";
        HintText.Text = signUp
            ? "No phone number. No feed. No audience."
            : "Your history stays on your own server.";
        SignInTab.Background = signUp ? Brushes.Transparent : (Brush)FindResource("ElevatedBrush");
        SignUpTab.Background = signUp ? (Brush)FindResource("ElevatedBrush") : Brushes.Transparent;
        SignInTab.Foreground = signUp ? (Brush)FindResource("MutedBrush") : (Brush)FindResource("TextBrush");
        SignUpTab.Foreground = signUp ? (Brush)FindResource("TextBrush") : (Brush)FindResource("MutedBrush");
        ErrorText.Visibility = Visibility.Collapsed;
        (signUp ? (Control)DisplayNameBox : UsernameBox).Focus();
    }

    private void ServerToggle_Click(object sender, RoutedEventArgs e)
    {
        ServerPanel.Visibility = ServerPanel.Visibility == Visibility.Visible ? Visibility.Collapsed : Visibility.Visible;
        if (ServerPanel.Visibility == Visibility.Visible) ServerBox.Focus();
    }

    private void PasswordBox_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter) Submit_Click(sender, e);
    }

    private async void Submit_Click(object sender, RoutedEventArgs e)
    {
        ErrorText.Visibility = Visibility.Collapsed;
        var username = UsernameBox.Text.Trim();
        var password = PasswordBox.Password;
        var displayName = DisplayNameBox.Text.Trim();
        if (username.Length < 3)
        {
            ShowError("Choose a username with at least 3 characters.");
            return;
        }
        if (password.Length < 8)
        {
            ShowError("Use a password with at least 8 characters.");
            return;
        }
        if (_signUp && displayName.Length == 0) displayName = username;

        SubmitButton.IsEnabled = false;
        SubmitButton.Content = _signUp ? "Creating your space…" : "Signing in…";
        try
        {
            Model.ServerUrl = string.IsNullOrWhiteSpace(ServerBox.Text) ? Model.ServerUrl : ServerBox.Text.Trim();
            if (_signUp) await Model.RegisterAsync(username, password, displayName);
            else await Model.LoginAsync(username, password);
        }
        catch (Exception error)
        {
            ShowError(error.Message);
        }
        finally
        {
            SubmitButton.IsEnabled = true;
            SubmitButton.Content = _signUp ? "Create my account" : "Enter Veil";
        }
    }

    private void ShowError(string message)
    {
        ErrorText.Text = message;
        ErrorText.Visibility = Visibility.Visible;
    }
}
