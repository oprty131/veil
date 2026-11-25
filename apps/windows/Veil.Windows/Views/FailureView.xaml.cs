using System.Windows;
using System.Windows.Controls;

namespace Veil.Windows.Views;

public partial class FailureView : UserControl
{
    public FailureView() => InitializeComponent();
    public event Action? RetryRequested;
    private void Retry_Click(object sender, RoutedEventArgs e) => RetryRequested?.Invoke();
}
