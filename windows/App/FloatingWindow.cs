using System.Runtime.InteropServices;
using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.Graphics;

namespace Eevee;

internal sealed partial class FloatingWindow : Window
{
    private const double Wide = 440, Gap = 12;
    private readonly Assistant it;
    private readonly Prefs prefs;
    private readonly Flower flower = new(40);
    private readonly StackPanel cards = new() { Spacing = 10 };
    private readonly Grid top, use;
    private readonly StackPanel teach;
    private readonly Button next;
    private readonly TextBlock lesson = Look.Text("");
    private readonly TextBlock used = Look.Text("", "Body", 2);
    private readonly StackPanel all;
    private readonly ScrollViewer scroll;
    private readonly Dictionary<string, (Card Of, CardView View)> drawn = [];
    private PointInt32? drag;
    private bool on;

    public FloatingWindow(Assistant it, Prefs prefs, Action open)
    {
        (this.it, this.prefs) = (it, prefs);
        Title = "Eevee";
        SystemBackdrop = new DesktopAcrylicBackdrop();
        var p = OverlappedPresenter.Create();
        p.SetBorderAndTitleBar(true, false);
        (p.IsAlwaysOnTop, p.IsResizable, p.IsMaximizable, p.IsMinimizable) = (true, false, false, false);
        AppWindow.SetPresenter(p);
        AppWindow.IsShownInSwitchers = false;
        top = Look.Spread(12, (flower, false), (new TalkBar(it, true), true));
        top.Background = new SolidColorBrush(Look.Of(0));
        top.DoubleTapped += (_, _) => open();
        top.PointerPressed += (_, e) => { if (e.GetCurrentPoint(top).Properties.IsLeftButtonPressed && top.CapturePointer(e.Pointer) && GetCursorPos(out var at)) drag = new PointInt32(at.X - AppWindow.Position.X, at.Y - AppWindow.Position.Y); };
        top.PointerMoved += (_, _) => { if (drag is { } d && GetCursorPos(out var at)) AppWindow.Move(new PointInt32(at.X - d.X, at.Y - d.Y)); };
        top.PointerReleased += (_, e) => { if (drag is null) return; drag = null; top.ReleasePointerCapture(e.Pointer); Keep(); };
        var stop = Look.Press("Stop", () => App.Reach?.StopHands());
        use = Look.Spread(12, (new Flower(28), false), (used, true), (stop, false));
        next = Look.Press("Next", () => App.Reach?.Board?.Next(), true);
        teach = Look.Stack(10, lesson, Look.Side(8, next, Look.Press("Stop", () => App.Reach?.Board?.Stop())));
        all = Look.Stack(12, top, use, teach, cards);
        (all.Padding, all.Width) = (new Thickness(12), Wide);
        scroll = new ScrollViewer { Content = all, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollMode = ScrollMode.Disabled };
        Content = scroll;
        all.SizeChanged += (_, _) => Fit();
        var esc = new KeyboardAccelerator { Key = Windows.System.VirtualKey.Escape };
        esc.Invoked += (_, e) => { e.Handled = true; if (it.Talking) it.EndTalk(); else foreach (var id in it.Floating) it.PutDown(id); };
        scroll.KeyboardAccelerators.Add(esc);
        scroll.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
        AppWindow.Closing += (_, e) => { e.Cancel = true; it.EndTalk(); };
        it.Changed += Draw;
    }

    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool GetCursorPos(out PointInt32 at);
    [DllImport("user32.dll")] private static extern uint GetDpiForWindow(nint window);

    private double Scale => GetDpiForWindow(WinRT.Interop.WindowNative.GetWindowHandle(this)) / 96.0;

    public void Theme(ElementTheme which) => scroll.RequestedTheme = which;

    private void Draw(Part what)
    {
        if ((what & (Part.Voice | Part.Phase | Part.Cards)) == 0) return;
        flower.Phase = it.Phase;
        if (!it.Shown) { if (on) { on = false; AppWindow.Hide(); cards.Children.Clear(); drawn.Clear(); } return; }
        top.Visibility = it.Overlaid ? Visibility.Visible : Visibility.Collapsed;
        (use.Visibility, used.Text) = (it.Using.Length > 0 ? Visibility.Visible : Visibility.Collapsed, $"Using {it.Using}. Esc stops it.");
        used.VerticalAlignment = VerticalAlignment.Center;
        (teach.Visibility, lesson.Text) = (it.Teaching.Length > 0 ? Visibility.Visible : Visibility.Collapsed, it.Teaching);
        next.Visibility = App.Reach?.Board?.Lesson is { Finished: false, Looking: false } ? Visibility.Visible : Visibility.Collapsed;
        var want = it.Floating.Where(it.Cards.ContainsKey).ToList();
        foreach (var gone in drawn.Keys.Except(want).ToList()) { cards.Children.Remove((UIElement)((FrameworkElement)drawn[gone].View).Parent); drawn.Remove(gone); }
        for (var i = 0; i < want.Count; i++)
        {
            var card = it.Cards[want[i]];
            if (drawn.TryGetValue(card.Id, out var old)) { if (!ReferenceEquals(old.Of, card)) { old.View.Show(card); if (!card.Waits && old.View.Parent is Grid { Children.Count: 1 } bare) bare.Children.Add(Off(card.Id)); drawn[card.Id] = (card, old.View); } continue; }
            var view = new CardView(it, card);
            drawn[card.Id] = (card, view);
            var held = new Grid { Children = { view } };
            if (!card.Waits) held.Children.Add(Off(card.Id));
            cards.Children.Insert(Math.Min(i, cards.Children.Count), held);
        }
        cards.Visibility = want.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        Fit();
        if (on) return;
        on = true;
        AppWindow.Show(false);
    }

    private Button Off(string id)
    {
        var off = Look.Icon("\uE711", "Close", () => it.PutDown(id), 10);
        (off.HorizontalAlignment, off.VerticalAlignment, off.Margin) = (HorizontalAlignment.Right, VerticalAlignment.Top, new Thickness(0, 4, 4, 0));
        return off;
    }

    private void Fit()
    {
        var area = Area();
        all.Measure(new Size(Wide, double.PositiveInfinity));
        var (w, h) = ((int)Math.Ceiling(Wide * Scale), (int)Math.Ceiling(Math.Min(all.DesiredSize.Height * Scale, area.Height * 0.8)));
        var (x, y) = (prefs.Number("floatX", 0.5), prefs.Number("floatY", 0));
        (w, h) = (w + AppWindow.Size.Width - AppWindow.ClientSize.Width, h + AppWindow.Size.Height - AppWindow.ClientSize.Height);
        AppWindow.MoveAndResize(new RectInt32(area.X + (int)((area.Width - w) * Math.Clamp(x, 0, 1)), area.Y + (int)(Gap * Scale) + (int)((area.Height - h - 2 * Gap * Scale) * Math.Clamp(y, 0, 1)), w, h));
    }

    private RectInt32 Area()
    {
        var area = on ? DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest) : GetCursorPos(out var at) ? DisplayArea.GetFromPoint(at, DisplayAreaFallback.Nearest) : DisplayArea.Primary;
        return area.WorkArea;
    }

    private void Keep()
    {
        var (area, at, size) = (Area(), AppWindow.Position, AppWindow.Size);
        prefs.Set("floatX", Math.Clamp((at.X - area.X) / (double)Math.Max(1, area.Width - size.Width), 0, 1));
        prefs.Set("floatY", Math.Clamp((at.Y - area.Y - Gap * Scale) / Math.Max(1, area.Height - size.Height - 2 * Gap * Scale), 0, 1));
    }

    public void Quit() { it.Changed -= Draw; Close(); }
}
