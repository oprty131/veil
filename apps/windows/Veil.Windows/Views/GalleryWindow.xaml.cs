using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using Veil.Windows.Core;

namespace Veil.Windows.Views;

public partial class GalleryWindow : Window
{
    private readonly List<AttachmentView> _images;
    private int _index;

    public GalleryWindow(IEnumerable<AttachmentView> images, AttachmentView start)
    {
        InitializeComponent();
        _images = images.Where(item => item.IsImage && item.ImageSource is not null).ToList();
        _index = Math.Max(0, _images.IndexOf(start));
        ShowCurrent();
    }

    private void ShowCurrent()
    {
        if (_images.Count == 0)
        {
            Picture.Source = null;
            TitleText.Text = "No image";
            CounterText.Text = "";
            PrevButton.Visibility = NextButton.Visibility = Visibility.Collapsed;
            return;
        }
        var image = _images[_index];
        Picture.Source = image.ImageSource;
        TitleText.Text = image.Filename;
        CounterText.Text = $"{_index + 1} / {_images.Count}";
        PrevButton.Visibility = _images.Count > 1 ? Visibility.Visible : Visibility.Collapsed;
        NextButton.Visibility = _images.Count > 1 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void Step(int delta)
    {
        if (_images.Count == 0) return;
        _index = (_index + delta + _images.Count) % _images.Count;
        ShowCurrent();
    }

    private void Prev_Click(object sender, RoutedEventArgs e) => Step(-1);
    private void Next_Click(object sender, RoutedEventArgs e) => Step(1);
    private void Close_Click(object sender, RoutedEventArgs e) => Close();

    private void Header_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.ButtonState == MouseButtonState.Pressed) DragMove();
    }

    private void Window_KeyDown(object sender, KeyEventArgs e)
    {
        switch (e.Key)
        {
            case Key.Left:
                Step(-1);
                break;
            case Key.Right:
                Step(1);
                break;
            case Key.Escape:
                Close();
                break;
        }
    }
}
