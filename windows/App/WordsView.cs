using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;

namespace Eevee;

internal sealed partial class WordsView : StackPanel
{
    private static readonly FontFamily Mono = new("Cascadia Mono, Consolas");
    private readonly List<(IReadOnlyList<Piece> Of, FrameworkElement View)> drawn = [];

    public WordsView(string text = "") { Spacing = 10; Show(text); }

    public void Show(string text)
    {
        List<List<Piece>> parts = [];
        foreach (var p in Words.Pieces(text))
            if (Flows(p) && parts.Count > 0 && Flows(parts[^1][0])) parts[^1].Add(p); else parts.Add([p]);
        var same = 0;
        while (same < parts.Count && same < drawn.Count && Same(parts[same], drawn[same].Of)) same++;
        while (drawn.Count > same) { Children.RemoveAt(drawn.Count - 1); drawn.RemoveAt(drawn.Count - 1); }
        foreach (var part in parts.Skip(same)) { var view = Build(part); drawn.Add((part, view)); Children.Add(view); }
    }

    private static bool Flows(Piece p) => p is Piece.Head or Piece.Said or Piece.Point or Piece.Quote;
    private static bool Same(IReadOnlyList<Piece> a, IReadOnlyList<Piece> b) => a.Count == b.Count && a.Zip(b).All(x => x.First is Piece.Grid g ? x.Second is Piece.Grid h && g.Columns.SequenceEqual(h.Columns) && g.Rows.Count == h.Rows.Count && g.Rows.Zip(h.Rows).All(r => r.First.SequenceEqual(r.Second)) : x.First == x.Second);

    private static FrameworkElement Build(IReadOnlyList<Piece> part)
    {
        switch (part[0])
        {
            case Piece.Code c: return Code(c.Text);
            case Piece.Line: return new Border { Style = Look.Style("Line"), Margin = new Thickness(0, 4, 0, 4) };
            case Piece.Grid g: return Table(g.Columns, g.Rows);
        }
        var block = new RichTextBlock { Style = Look.Style("Words") };
        if (Reading.Step != 1) (block.FontSize, block.LineHeight) = (block.FontSize * Reading.Scale, block.LineHeight * Reading.Scale);
        foreach (var p in part)
        {
            var line = new Paragraph { Margin = new Thickness(0, block.Blocks.Count == 0 ? 0 : 8, 0, 0) };
            switch (p)
            {
                case Piece.Head h: line.FontSize = 17 * Reading.Scale; line.FontWeight = FontWeights.SemiBold; Put(line.Inlines, h.Text); break;
                case Piece.Said s: Put(line.Inlines, s.Text); break;
                case Piece.Quote q: line.Margin = new Thickness(14, 8, 0, 0); line.FontStyle = Windows.UI.Text.FontStyle.Italic; Put(line.Inlines, q.Text); break;
                case Piece.Point t:
                    var hang = t.Mark == "•" ? 16 : 24;
                    line.Margin = new Thickness(hang + t.Depth * 18, block.Blocks.Count == 0 ? 0 : 5, 0, 0);
                    line.TextIndent = -hang;
                    line.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = t.Mark + (t.Mark == "•" ? "\u2002\u2009" : "\u2002") });
                    Put(line.Inlines, t.Text);
                    break;
            }
            block.Blocks.Add(line);
        }
        return block;
    }

    public static void Put(InlineCollection to, string text)
    {
        foreach (var r in Words.Inline(text))
        {
            var run = new Microsoft.UI.Xaml.Documents.Run { Text = r.Text };
            switch (r.Tone)
            {
                case Tone.Bold: run.FontWeight = FontWeights.SemiBold; break;
                case Tone.Lean: run.FontStyle = Windows.UI.Text.FontStyle.Italic; break;
                case Tone.Code: run.FontFamily = Mono; run.FontSize = 13 * Reading.Scale; break;
                case Tone.Link:
                    var link = new Hyperlink { NavigateUri = new Uri(r.Address) };
                    link.Inlines.Add(run);
                    ToolTipService.SetToolTip(link, r.Address);
                    to.Add(link);
                    continue;
            }
            to.Add(run);
        }
    }

    public static FrameworkElement Code(string text)
    {
        var said = new TextBlock { Text = text, FontFamily = Mono, FontSize = 13 * Reading.Scale, IsTextSelectionEnabled = true, TextWrapping = TextWrapping.NoWrap };
        var copy = Look.Icon("copy", "Copy", () => App.Copy(text));
        copy.HorizontalAlignment = HorizontalAlignment.Right;
        copy.VerticalAlignment = VerticalAlignment.Top;
        copy.Margin = new Thickness(0, -7, -7, -7);
        var all = new Grid { Children = { new ScrollViewer { Content = said, HorizontalScrollMode = ScrollMode.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, Padding = new Thickness(0, 0, 36, 0) }, copy } };
        var box = Look.Boxed("Well", all);
        Look.Hovering(box, copy);
        return box;
    }

    public static FrameworkElement Table(IReadOnlyList<string> columns, IReadOnlyList<IReadOnlyList<string>> rows)
    {
        var grid = new Grid();
        foreach (var _ in columns) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto, MaxWidth = 320 });
        void Row(IReadOnlyList<string> cells, bool head)
        {
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var r = grid.RowDefinitions.Count - 1;
            if (r > 0) { var line = new Border { Style = Look.Style("Line"), VerticalAlignment = VerticalAlignment.Top }; Grid.SetRow(line, r); Grid.SetColumnSpan(line, Math.Max(1, columns.Count)); grid.Children.Add(line); }
            for (var c = 0; c < columns.Count; c++)
            {
                var cell = new TextBlock { Style = Look.Style(head ? "Strong" : "Body"), Margin = new Thickness(c == 0 ? 0 : 20, 8, 0, 8), IsTextSelectionEnabled = true };
                Put(cell.Inlines, c < cells.Count ? cells[c] : "");
                Grid.SetRow(cell, r);
                Grid.SetColumn(cell, c);
                grid.Children.Add(cell);
            }
        }
        if (columns.Any(c => c.Length > 0)) Row(columns, true);
        foreach (var r in rows) Row(r, false);
        return new ScrollViewer { Content = grid, HorizontalScrollMode = ScrollMode.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled };
    }
}
