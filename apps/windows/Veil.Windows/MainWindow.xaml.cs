using System.ComponentModel;
using System.Windows;
using System.Windows.Input;
using Veil.Windows.Core;
using Veil.Windows.Views;

namespace Veil.Windows;

public partial class MainWindow : Window
{
    private readonly AppModel _model = new();
    private bool _started;

    public MainWindow()
    {
        InitializeComponent();
        DataContext = _model;
        RootHost.Content = new SplashView();
        _model.PropertyChanged += Model_PropertyChanged;
        Loaded += OnLoaded;
        Closed += (_, _) => _model.Dispose();
    }

    private async void OnLoaded(object sender, RoutedEventArgs e)
    {
        if (_started) return;
        _started = true;
        await _model.InitializeAsync();
        ShowPhase();
    }

    private void Model_PropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(AppModel.Phase))
        {
            Dispatcher.BeginInvoke(new Action(ShowPhase));
        }
    }

    private void ShowPhase()
    {
        switch (_model.Phase)
        {
            case AppPhase.Loading:
                RootHost.Content = new SplashView();
                break;
            case AppPhase.SignedOut:
                RootHost.Content = new AuthView(_model);
                break;
            case AppPhase.Ready:
                if (RootHost.Content is not ChatView) RootHost.Content = new ChatView(_model);
                break;
            case AppPhase.Failed:
                var failure = new FailureView { DataContext = _model };
                failure.RetryRequested += async () =>
                {
                    RootHost.Content = new SplashView();
                    await _model.InitializeAsync();
                    ShowPhase();
                };
                RootHost.Content = failure;
                break;
        }
    }

    private async void AcceptCall_Click(object sender, RoutedEventArgs e)
    {
        var incoming = _model.IncomingCall;
        if (incoming is null) return;
        try
        {
            var call = await _model.AcceptCallAsync(incoming.Id);
            var window = new CallWindow(_model, call) { Owner = this };
            window.Show();
        }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "Veil call", MessageBoxButton.OK, MessageBoxImage.Warning);
        }
    }

    private async void RejectCall_Click(object sender, RoutedEventArgs e)
    {
        var incoming = _model.IncomingCall;
        if (incoming is null) return;
        try { await _model.RejectCallAsync(incoming.Id); }
        catch (Exception error) { MessageBox.Show(this, error.Message, "Veil call", MessageBoxButton.OK, MessageBoxImage.Warning); }
    }

    private void TitleBar_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.ClickCount == 2)
        {
            ToggleMaximize();
            return;
        }
        if (e.ButtonState == MouseButtonState.Pressed) DragMove();
    }

    private void Minimize_Click(object sender, RoutedEventArgs e) => WindowState = WindowState.Minimized;

    private void Maximize_Click(object sender, RoutedEventArgs e) => ToggleMaximize();

    private void ToggleMaximize()
    {
        WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
        MaximizeButton.Content = WindowState == WindowState.Maximized ? "❐" : "□";
    }

    private void Close_Click(object sender, RoutedEventArgs e) => Close();
}
