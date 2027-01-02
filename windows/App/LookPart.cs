using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace Eevee;

internal static class Reading
{
    public static readonly double[] Steps = [0.85, 1, 1.15, 1.3, 1.5, 1.75];
    public static readonly string[] Names = ["Small", "Usual", "Large", "Larger", "Very large", "Largest"];
    public static int Step { get; private set; } = 1;
    public static double Scale => Steps[Step];
    public static event Action? Changed;
    public static void Be(int step, Prefs? keep) { Step = Math.Clamp(step, 0, Steps.Length - 1); keep?.Set("textSize", Step); Changed?.Invoke(); }
}

internal sealed partial class LookPart : UserControl
{
    private readonly Prefs prefs;
    private readonly StackPanel shapes = Look.Side(6), colours = Look.Side(6);

    public LookPart(Prefs prefs, FrameworkElement theme)
    {
        this.prefs = prefs;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        var flower = new Flower(132) { HorizontalAlignment = HorizontalAlignment.Center, Phase = Phase.Listening };
        var acts = new SelectorBar { HorizontalAlignment = HorizontalAlignment.Center };
        foreach (var (name, phase) in new[] { ("Listening", Phase.Listening), ("Thinking", Phase.Thinking), ("Working", Phase.Working), ("Speaking", Phase.Speaking), ("Asleep", Phase.Asleep) }) acts.Items.Add(new SelectorBarItem { Text = name, Tag = phase });
        acts.SelectedItem = acts.Items[0];
        acts.SelectionChanged += (_, _) => { if (acts.SelectedItem?.Tag is Phase p) flower.Phase = p; };
        AutomationProperties.SetName(acts, "What Eevee is doing");
        var size = new ComboBox { MinWidth = Look.Control };
        foreach (var n in Reading.Names) size.Items.Add(new ComboBoxItem { Content = n });
        size.SelectedIndex = Reading.Step;
        size.SelectionChanged += (_, _) => { if (size.SelectedIndex != Reading.Step) Reading.Be(size.SelectedIndex, prefs); };
        Reading.Changed += () => size.SelectedIndex = Reading.Step;
        foreach (var s in Enum.GetValues<Shape>()) shapes.Children.Add(Choice(s.ToString(), new Flower(34, s), () => Be(s, Body.Colour)));
        for (var i = 0; i < Body.Colours.Length; i++) { var n = i; colours.Children.Add(Choice(Body.Colours[i].Name, new Ellipse { Width = 24, Height = 24, Fill = new SolidColorBrush(Look.Of(Body.Colours[i].Of)), Stroke = new SolidColorBrush(Look.Of(0x40808080)), StrokeThickness = 1 }, () => Be(Body.Shape, n))); }
        var page = Look.Stack(10, Parts.Card(Look.Stack(18, flower, acts)), Parts.Row("Text in the chat", "", size), Parts.Row("Theme", "", theme), Parts.Head("Character"), Parts.Row("Shape", "", shapes), Parts.Row("Colour", "", colours));
        Parts.Gather(page);
        Content = page;
        Mark();
    }

    private static Button Choice(string name, FrameworkElement inside, Action act)
    {
        var b = new Button { Style = Look.Style("Row"), Width = 46, Height = 46, MinHeight = 0, Padding = new Thickness(0), CornerRadius = new CornerRadius(12), HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center, Content = inside };
        AutomationProperties.SetName(b, name);
        ToolTipService.SetToolTip(b, name);
        b.Click += (_, _) => act();
        return b;
    }

    private void Be(Shape shape, int colour)
    {
        prefs.Set("shape", (double)(int)shape);
        prefs.Set("color", (double)colour);
        Body.Be(shape, colour);
        Mark();
    }

    private void Mark()
    {
        void Each(StackPanel all, int now)
        {
            for (var i = 0; i < all.Children.Count; i++)
                if (all.Children[i] is Button b) { (b.BorderThickness, b.BorderBrush) = (new Thickness(i == now ? 1.5 : 0), (Brush)Application.Current.Resources["MarkerBrush"]); AutomationProperties.SetItemStatus(b, i == now ? "Selected" : ""); }
        }
        Each(shapes, (int)Body.Shape);
        Each(colours, Body.Colour);
    }
}
