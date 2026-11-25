using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using Veil.Windows.Core;

namespace Veil.Windows.Views;

public partial class SearchDialog : Window
{
    private readonly AppModel _model;
    private readonly DispatcherTimer _debounce;
    private bool _searching;
    private bool _pending;

    public SearchDialog(AppModel model)
    {
        InitializeComponent();
        _model = model;
        DataContext = model;
        _debounce = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(280) };
        _debounce.Tick += async (_, _) =>
        {
            _debounce.Stop();
            await SearchAsync();
        };
        Loaded += (_, _) => QueryBox.Focus();
        Closed += (_, _) => _debounce.Stop();
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape) Close();
        };
    }

    private void Header_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.ButtonState == MouseButtonState.Pressed) DragMove();
    }

    private void Close_Click(object sender, RoutedEventArgs e) => Close();

    private void QueryBox_TextChanged(object sender, TextChangedEventArgs e)
    {
        _debounce.Stop();
        _debounce.Start();
    }

    private async Task SearchAsync()
    {
        if (_searching)
        {
            _pending = true;
            return;
        }
        _searching = true;
        try
        {
            await _model.SearchAsync(QueryBox.Text);
        }
        finally
        {
            _searching = false;
            if (_pending)
            {
                _pending = false;
                _debounce.Stop();
                _debounce.Start();
            }
        }
    }

    private async void OpenPerson_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement element || element.Tag is not User user) return;
        await _model.StartDirectAsync(user);
        Close();
    }

    private async void OpenHit_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement element || element.Tag is not SearchHit hit) return;
        var conversation = _model.Conversations.FirstOrDefault(item => item.Id == hit.ConversationId);
        if (conversation is null) return;
        await _model.SelectConversationAsync(conversation);
        Close();
    }
}
