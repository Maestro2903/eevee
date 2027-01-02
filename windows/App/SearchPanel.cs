using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.System;

namespace Eevee;

internal sealed partial class SearchPanel : Grid
{
    private readonly Assistant it;
    private readonly TextBox box = new() { PlaceholderText = "Search chats", BorderThickness = new Thickness(0), FontSize = 16 };
    private readonly StackPanel list = new();
    private readonly List<(Line Row, Action Act)> rows = [];
    private int at;

    public SearchPanel(Assistant it)
    {
        this.it = it;
        Visibility = Visibility.Collapsed;
        Background = new SolidColorBrush(Look.Of(0x33000000));
        foreach (var n in new[] { "TextControlBackground", "TextControlBackgroundFocused", "TextControlBackgroundPointerOver" }) box.Resources[n] = new SolidColorBrush(Look.Of(0));
        box.Resources["TextControlBorderThemeThicknessFocused"] = new Thickness(0);
        AutomationProperties.SetName(box, "Search chats");
        var glass = Look.Glyph("search", 18);
        glass.Style = Look.Style("IconOff");
        var top = Look.Spread(6, (glass, false), (box, true));
        (top.Padding, top.Height) = (new Thickness(18, 0, 10, 0), 54);
        var scroll = new ScrollViewer { Content = list, MaxHeight = 380, HorizontalScrollMode = ScrollMode.Disabled };
        list.Padding = new Thickness(8);
        var card = Look.Boxed("Glass", Look.Stack(0, top, new Border { Style = Look.Style("Line") }, scroll));
        (card.Width, card.CornerRadius, card.VerticalAlignment, card.Margin) = (560, new CornerRadius(20), VerticalAlignment.Top, new Thickness(16, 92, 16, 16));
        Children.Add(card);
        SizeChanged += (_, e) => card.Width = Math.Min(560, e.NewSize.Width - 32);
        Tapped += (_, e) => { if (ReferenceEquals(e.OriginalSource, this)) Close(); };
        box.TextChanged += (_, _) => it.Find(box.Text);
        box.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == VirtualKey.Escape) Close();
            else if (e.Key == VirtualKey.Down) Move(1);
            else if (e.Key == VirtualKey.Up) Move(-1);
            else if (e.Key == VirtualKey.Enter && rows.Count > 0) { var act = rows[at].Act; Close(); act(); }
            else return;
            e.Handled = true;
        };
        it.Changed += p => { if (Visibility == Visibility.Visible && (p & (Part.Found | Part.Talks)) != 0) Draw(); };
    }

    public void Open()
    {
        Visibility = Visibility.Visible;
        box.Text = "";
        Draw();
        DispatcherQueue.TryEnqueue(() => box.Focus(FocusState.Programmatic));
    }

    public void Close() { Visibility = Visibility.Collapsed; it.Find(""); }

    private void Move(int by)
    {
        if (rows.Count == 0) return;
        rows[at].Row.On = false;
        at = (at + by + rows.Count) % rows.Count;
        rows[at].Row.On = true;
        rows[at].Row.StartBringIntoView();
    }

    private void Draw()
    {
        list.Children.Clear();
        rows.Clear();
        at = 0;
        void Row(Talk t, string text)
        {
            var words = text.Length > 0 ? Look.Stack(1, Look.Text(t.Title, "Body", 1), Look.Text(text, "Small", 1)) : (FrameworkElement)Look.Text(t.Title, "Body", 1);
            var day = t.Started.LocalDateTime;
            void Act() => it.Open(t);
            var row = new Line(Look.Spread(12, (words, true), (Look.Text(day.Date == DateTime.Today ? day.ToString("t") : day.ToString("d MMM"), "Small", 1), false)), t.Title, () => { Close(); Act(); }) { Height = text.Length > 0 ? 52 : 38 };
            rows.Add((row, Act));
            list.Children.Add(row);
        }
        if (it.Query.Length == 0) foreach (var t in it.Talks.Take(8)) Row(t, "");
        else foreach (var f in it.Found.Take(20)) Row(f.Talk, f.Text);
        if (rows.Count > 0) rows[0].Row.On = true;
        else { var none = Look.Text(it.Query.Length == 0 ? "No chats yet" : "Nothing found", "Quiet"); none.Margin = new Thickness(10, 12, 10, 12); list.Children.Add(none); }
    }
}
