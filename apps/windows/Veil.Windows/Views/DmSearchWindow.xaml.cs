using System.Windows;
using System.Windows.Controls;
using Veil.Windows.Core;

namespace Veil.Windows.Views;

public partial class DmSearchWindow : Window
{
    private readonly AppModel _model;
    private readonly Action<MessageView> _onJump;

    public DmSearchWindow(AppModel model, Action<MessageView> onJump)
    {
        InitializeComponent();
        _model = model;
        _onJump = onJump;
        Filter();
    }

    private void Filter_Changed(object sender, RoutedEventArgs e) => Filter();

    private void Filter()
    {
        if (ResultsList is null) return;
        var needle = QueryBox?.Text?.Trim().ToLowerInvariant() ?? "";
        var kind = (KindBox?.SelectedItem as ComboBoxItem)?.Content?.ToString() ?? "All";
        var age = (AgeBox?.SelectedItem as ComboBoxItem)?.Content?.ToString() ?? "All time";
        var now = DateTimeOffset.Now;
        var results = _model.Messages.AsEnumerable().Reverse().Where(view =>
        {
            if (view.IsDeleted) return false;
            switch (kind)
            {
                case "Photos" when !view.Attachments.Any(item => item.IsImage):
                case "Videos" when !view.Attachments.Any(item => item.IsVideo):
                case "Files" when !view.Attachments.Any(item => !item.IsImage && !item.IsVideo && item.Attachment.Kind != "audio"):
                case "Voice" when !view.Attachments.Any(item => item.Attachment.Kind == "audio"):
                    return false;
            }
            if (age != "All time" && DateTimeOffset.TryParse(view.Message.CreatedAt, out var created))
            {
                var limit = age switch
                {
                    "Today" => TimeSpan.FromDays(1),
                    "7 days" => TimeSpan.FromDays(7),
                    "30 days" => TimeSpan.FromDays(30),
                    _ => TimeSpan.MaxValue,
                };
                if (now - created.ToLocalTime() > limit) return false;
            }
            if (needle.Length == 0) return true;
            var haystack = string.Join(" ", new[]
            {
                view.Message.Body.Text ?? "",
                view.Message.Body.Caption ?? "",
                string.Join(" ", view.Attachments.Select(item => item.Filename)),
            }).ToLowerInvariant();
            return haystack.Contains(needle);
        }).ToList();
        ResultsList.ItemsSource = results;
        CountText.Text = results.Count == 1 ? "1 result" : $"{results.Count} results";
    }

    private void Results_DoubleClick(object sender, System.Windows.Input.MouseButtonEventArgs e) => OpenSelected();

    private void Open_Click(object sender, RoutedEventArgs e) => OpenSelected();

    private void OpenSelected()
    {
        if (ResultsList.SelectedItem is MessageView view)
        {
            _onJump(view);
            Close();
        }
    }

    private void Close_Click(object sender, RoutedEventArgs e) => Close();
}
