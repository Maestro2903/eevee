using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Storage.Streams;

namespace Eevee;

internal static class Look
{
    public static void Size(Window window, int wide, int high)
    {
        var area = Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(window.AppWindow.Id, Microsoft.UI.Windowing.DisplayAreaFallback.Nearest).WorkArea;
        var zoom = Eyes.Zoom(area);
        var (w, h) = (Math.Min((int)(wide * zoom), area.Width * 94 / 100), Math.Min((int)(high * zoom), area.Height * 94 / 100));
        window.AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(area.X + (area.Width - w) / 2, area.Y + (area.Height - h) / 2, w, h));
    }

    public const double Column = 820, Control = 200;
    public static Thickness Page => new(24, 20, 24, 48);

    public static ScrollViewer Scroll(FrameworkElement page)
    {
        var room = new Grid { Children = { page }, HorizontalAlignment = HorizontalAlignment.Left };
        var s = new ScrollViewer { Content = room, HorizontalScrollMode = ScrollMode.Disabled };
        page.HorizontalAlignment = HorizontalAlignment.Center;
        s.SizeChanged += (_, e) => (room.Width, page.Width) = (e.NewSize.Width, Math.Min(page.MaxWidth, Math.Max(0, e.NewSize.Width - page.Margin.Left - page.Margin.Right)));
        return s;
    }

    public static StackPanel Sheet(double gap, params UIElement?[] all) { var s = Stack(gap, all); (s.MaxWidth, s.Padding) = (Column, Page); return s; }

    public static T Detached<T>(T e) where T : FrameworkElement
    {
        switch (e.Parent ?? VisualTreeHelper.GetParent(e)) { case Panel p: p.Children.Remove(e); break; case Border b: b.Child = null; break; case ContentControl c: c.Content = null; break; }
        return e;
    }

    private const string Xaml = """
        <ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
          <ResourceDictionary.ThemeDictionaries>
            <ResourceDictionary x:Key="Light">
              <SolidColorBrush x:Key="SoftBrush" Color="#266E4FC6"/>
              <SolidColorBrush x:Key="CardBrush" Color="#B3FFFFFF"/>
              <SolidColorBrush x:Key="WellBrush" Color="#0A211F26"/>
              <SolidColorBrush x:Key="LineBrush" Color="#14211F26"/>
              <SolidColorBrush x:Key="PetalBrush" Color="#CDB4F2"/>
            </ResourceDictionary>
            <ResourceDictionary x:Key="Dark">
              <SolidColorBrush x:Key="SoftBrush" Color="#2ECDB4F2"/>
              <SolidColorBrush x:Key="CardBrush" Color="#0FFFFFFF"/>
              <SolidColorBrush x:Key="WellBrush" Color="#0DFFFFFF"/>
              <SolidColorBrush x:Key="LineBrush" Color="#17FFFFFF"/>
              <SolidColorBrush x:Key="PetalBrush" Color="#CDB4F2"/>
            </ResourceDictionary>
            <ResourceDictionary x:Key="HighContrast">
              <SolidColorBrush x:Key="SoftBrush" Color="{ThemeResource SystemColorWindowColor}"/>
              <SolidColorBrush x:Key="CardBrush" Color="{ThemeResource SystemColorWindowColor}"/>
              <SolidColorBrush x:Key="WellBrush" Color="{ThemeResource SystemColorWindowColor}"/>
              <SolidColorBrush x:Key="LineBrush" Color="{ThemeResource SystemColorWindowTextColor}"/>
              <SolidColorBrush x:Key="PetalBrush" Color="#CDB4F2"/>
            </ResourceDictionary>
          </ResourceDictionary.ThemeDictionaries>
          <Style x:Key="Body" TargetType="TextBlock"><Setter Property="FontSize" Value="14"/><Setter Property="TextWrapping" Value="Wrap"/></Style>
          <Style x:Key="Quiet" TargetType="TextBlock" BasedOn="{StaticResource Body}"><Setter Property="Foreground" Value="{ThemeResource TextFillColorSecondaryBrush}"/></Style>
          <Style x:Key="Small" TargetType="TextBlock" BasedOn="{StaticResource Quiet}"><Setter Property="FontSize" Value="12"/></Style>
          <Style x:Key="Strong" TargetType="TextBlock" BasedOn="{StaticResource Body}"><Setter Property="FontWeight" Value="SemiBold"/></Style>
          <Style x:Key="Wrong" TargetType="TextBlock" BasedOn="{StaticResource Body}"><Setter Property="Foreground" Value="{ThemeResource SystemFillColorCriticalBrush}"/></Style>
          <Style x:Key="Head" TargetType="TextBlock" BasedOn="{StaticResource Strong}"><Setter Property="FontSize" Value="18"/><Setter Property="FontFamily" Value="Segoe UI Variable Display"/></Style>
          <Style x:Key="Title" TargetType="TextBlock" BasedOn="{StaticResource Head}"><Setter Property="FontSize" Value="28"/></Style>
          <Style x:Key="Card" TargetType="Border"><Setter Property="Background" Value="{ThemeResource CardBackgroundFillColorDefaultBrush}"/><Setter Property="BorderBrush" Value="{ThemeResource CardStrokeColorDefaultBrush}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/></Style>
          <Style x:Key="Mine" TargetType="Border"><Setter Property="Background" Value="{ThemeResource SoftBrush}"/><Setter Property="CornerRadius" Value="12"/><Setter Property="Padding" Value="14,9"/><Setter Property="HorizontalAlignment" Value="Right"/></Style>
          <Style x:Key="Well" TargetType="Border"><Setter Property="Background" Value="{ThemeResource WellBrush}"/><Setter Property="CornerRadius" Value="6"/><Setter Property="Padding" Value="12,10"/></Style>
          <Style x:Key="Chip" TargetType="Border"><Setter Property="Background" Value="{ThemeResource SoftBrush}"/><Setter Property="CornerRadius" Value="6"/></Style>
          <Style x:Key="Box" TargetType="Border"><Setter Property="Background" Value="{ThemeResource CardBackgroundFillColorDefaultBrush}"/><Setter Property="BorderBrush" Value="{ThemeResource ControlStrokeColorDefaultBrush}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="16"/><Setter Property="Padding" Value="8"/></Style>
          <Style x:Key="Line" TargetType="Border"><Setter Property="Background" Value="{ThemeResource LineBrush}"/><Setter Property="Height" Value="1"/></Style>
          <Style x:Key="Bar" TargetType="Rectangle"><Setter Property="Fill" Value="{ThemeResource AccentFillColorDefaultBrush}"/></Style>
          <Style x:Key="Petal" TargetType="Path" xmlns:s="using:Microsoft.UI.Xaml.Shapes"><Setter Property="Fill" Value="{ThemeResource PetalBrush}"/></Style>
          <Style x:Key="Words" TargetType="RichTextBlock"><Setter Property="FontSize" Value="15"/><Setter Property="LineHeight" Value="23"/><Setter Property="IsTextSelectionEnabled" Value="True"/></Style>
          <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource DefaultButtonStyle}"><Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/><Setter Property="Padding" Value="0"/><Setter Property="Width" Value="32"/><Setter Property="Height" Value="32"/></Style>
          <Style x:Key="Row" TargetType="Button" BasedOn="{StaticResource DefaultButtonStyle}"><Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/><Setter Property="Padding" Value="12,8"/><Setter Property="HorizontalAlignment" Value="Stretch"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/></Style>
        </ResourceDictionary>
        """;

    private static readonly Dictionary<string, Style> Known = [];

    public static void Begin(ResourceDictionary into)
    {
        foreach (var (name, hex) in new (string, uint)[] { ("SystemAccentColor", 0xFF6E4FC6), ("SystemAccentColorLight1", 0xFF9C80DC), ("SystemAccentColorLight2", 0xFFCDB4F2), ("SystemAccentColorLight3", 0xFFE0D1F8), ("SystemAccentColorDark1", 0xFF6E4FC6), ("SystemAccentColorDark2", 0xFF5B3FAE), ("SystemAccentColorDark3", 0xFF482F90) }) into[name] = Of(hex);
        into.MergedDictionaries.Add(new XamlControlsResources());
        into.MergedDictionaries.Add((ResourceDictionary)XamlReader.Load(Xaml.Replace(" xmlns:s=\"using:Microsoft.UI.Xaml.Shapes\"", "")));
    }

    public static Windows.UI.Color Of(uint argb) => Windows.UI.Color.FromArgb((byte)(argb >> 24), (byte)(argb >> 16), (byte)(argb >> 8), (byte)argb);
    public static Style Style(string name) => Known.TryGetValue(name, out var s) ? s : Known[name] = (Style)Application.Current.Resources[name];

    public static TextBlock Text(string text, string style = "Body", int lines = 0) => new() { Text = text, Style = Style(style), MaxLines = lines, TextTrimming = lines > 0 ? TextTrimming.CharacterEllipsis : TextTrimming.None, TextWrapping = lines == 1 ? TextWrapping.NoWrap : TextWrapping.Wrap };
    public static TextBlock Chosen(string text, string style = "Body") { var t = Text(text, style); t.IsTextSelectionEnabled = true; return t; }
    public static FontIcon Glyph(string code, double size = 16) => new() { Glyph = code, FontSize = size };

    public static StackPanel Stack(double gap, params UIElement?[] all) => Fill(new StackPanel { Spacing = gap }, all);
    public static StackPanel Side(double gap, params UIElement?[] all) => Fill(new StackPanel { Spacing = gap, Orientation = Orientation.Horizontal }, all);
    private static StackPanel Fill(StackPanel p, UIElement?[] all) { foreach (var one in all) if (one is not null) p.Children.Add(one); return p; }

    public static Grid Spread(double gap, params (FrameworkElement What, bool Wide)[] all)
    {
        var g = new Grid { ColumnSpacing = gap };
        foreach (var (what, wide) in all)
        {
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = wide ? new GridLength(1, GridUnitType.Star) : GridLength.Auto });
            Grid.SetColumn(what, g.ColumnDefinitions.Count - 1);
            if (what.VerticalAlignment == VerticalAlignment.Stretch) what.VerticalAlignment = VerticalAlignment.Center;
            g.Children.Add(what);
        }
        return g;
    }

    public static Border Boxed(string style, UIElement inside, Thickness? pad = null) { var b = new Border { Style = Style(style), Child = inside }; if (pad is { } p) b.Padding = p; return b; }
    public static Thickness All(double n) => new(n);

    public static Button Press(string text, Action act, bool main = false)
    {
        var b = new Button { Content = text };
        if (main) b.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
        b.Click += (_, _) => act();
        return b;
    }

    public static Button Icon(string glyph, string name, Action act, double size = 14)
    {
        var b = new Button { Content = Glyph(glyph, size), Style = Style("Icon") };
        AutomationProperties.SetName(b, name);
        ToolTipService.SetToolTip(b, name);
        b.Click += (_, _) => act();
        return b;
    }

    public static Image Logo(Service service, double size = 20)
    {
        var image = new Image { Width = size, Height = size };
        void Draw() => _ = Load(image, service.Id switch { "own" => "ollama", "chatgpt" => "openai", var id => id }, image.ActualTheme == ElementTheme.Dark);
        image.Loaded += (_, _) => Draw();
        image.ActualThemeChanged += (_, _) => Draw();
        return image;
    }

    private static async Task Load(Image into, string name, bool dark)
    {
        try
        {
            var svg = await File.ReadAllTextAsync(Path.Combine(AppContext.BaseDirectory, "Logos", name + ".svg"));
            if (dark) svg = svg.Replace("#000000", "#ffffff").Replace("#000", "#fff").Replace("currentColor", "#fff");
            if (!svg.Contains("fill=", StringComparison.Ordinal) && dark) svg = svg.Replace("<svg", "<svg fill=\"#fff\"");
            using var stream = new InMemoryRandomAccessStream();
            using (var writer = new DataWriter(stream)) { writer.WriteString(svg); await writer.StoreAsync(); writer.DetachStream(); }
            stream.Seek(0);
            var source = new SvgImageSource { RasterizePixelWidth = into.Width * 2, RasterizePixelHeight = into.Height * 2 };
            await source.SetSourceAsync(stream);
            into.Source = source;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException) { }
    }

    public static void Hovering(FrameworkElement over, UIElement shows)
    {
        shows.Opacity = 0;
        shows.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(120) };
        over.PointerEntered += (_, _) => shows.Opacity = 1;
        over.PointerExited += (_, _) => shows.Opacity = 0;
        shows.GotFocus += (_, _) => shows.Opacity = 1;
        shows.LostFocus += (_, _) => shows.Opacity = 0;
    }
}
