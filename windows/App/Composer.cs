using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;
using Windows.System;
using Windows.UI.Core;

namespace Eevee;

internal sealed partial class Composer : UserControl
{
    private readonly Assistant it;
    private readonly TextBox box;
    private readonly ContentControl given = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch, Visibility = Visibility.Collapsed };
    private readonly StackPanel fixing;
    private readonly Button send, stop, talk;
    private readonly StackPanel talking;
    private readonly Bars wave;
    private readonly Button mute, hush, end;
    private readonly DropDownButton model;
    private readonly ModelPicker picker;
    private string? correcting;

    public Composer(Assistant it)
    {
        this.it = it;
        box = new TextBox { PlaceholderText = "Ask Eevee", AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MaxHeight = 220, BorderThickness = new Thickness(0), FontSize = 15, Padding = new Thickness(12, 10, 12, 6), Background = new SolidColorBrush(Look.Of(0)) };
        foreach (var n in new[] { "TextControlBackgroundFocused", "TextControlBackgroundPointerOver", "TextControlBackground" }) box.Resources[n] = new SolidColorBrush(Look.Of(0));
        foreach (var n in new[] { "TextControlBorderThemeThicknessFocused", "TextControlBorderThemeThickness" }) box.Resources[n] = new Thickness(0);
        AutomationProperties.SetName(box, "Message Eevee");
        box.PreviewKeyDown += Key;
        box.TextChanged += (_, _) => Buttons();
        box.Paste += Paste;
        var add = Look.Icon("add", "Add a picture or file", () => App.Try(Pick), 16);
        picker = new ModelPicker(it);
        model = new DropDownButton { Background = new SolidColorBrush(Look.Of(0)), BorderThickness = new Thickness(0), Padding = new Thickness(8, 0, 8, 0), Height = 32, Flyout = picker };
        ToolTipService.SetToolTip(model, "Change the model");
        send = Round("arrow_up", "Send", Send);
        stop = Round("stop_filled", "Stop", it.Interrupt);
        talk = Round("device_eq", "Talk to Eevee", it.Toggle);
        end = Round("dismiss", "End the conversation", it.EndTalk);
        wave = new Bars(() => it.Phase switch { Phase.Listening => it.Level * it.Level, Phase.Speaking => 0.5, _ => 0.02 }) { Margin = new Thickness(4, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center };
        mute = Look.Icon("mic", "Mute", () => it.Muted = !it.Muted);
        hush = Look.Icon("stop_filled", "Stop this answer", it.Interrupt, 16);
        talking = Look.Side(2, wave, mute, hush);
        fixing = Look.Side(8, Look.Glyph("edit", 12), Look.Text("Editing your message", "Small"), Look.Icon("dismiss", "Stop editing", () => it.Correct(null), 10));
        fixing.Padding = new Thickness(8, 0, 0, 4);
        foreach (var c in fixing.Children.OfType<FrameworkElement>()) c.VerticalAlignment = VerticalAlignment.Center;
        var ends = new Grid { Children = { send, stop, talk, end } };
        foreach (var e in new FrameworkElement[] { add, model, talking, ends }) e.VerticalAlignment = VerticalAlignment.Bottom;
        (add.Margin, model.Margin, talking.Margin) = (new Thickness(0, 0, 0, 1), new Thickness(0, 0, 0, 2), new Thickness(0, 0, 0, 1));
        var row = Look.Spread(4, (add, false), (box, true), (model, false), (talking, false), (ends, false));
        given.Margin = new Thickness(8, 8, 8, 4);
        (box.Padding, box.MinHeight, box.CornerRadius, box.FontFamily) = (new Thickness(4, 7, 8, 7), 36, new CornerRadius(0), (Microsoft.UI.Xaml.Media.FontFamily)Application.Current.Resources["Geist"]);
        Content = Look.Boxed("Box", Look.Stack(0, fixing, given, row));
        it.Composing = () => box.Text.Length > 0;
        it.Changed += Draw;
        it.Composes += text => { box.Text = text.Replace("\n", "\r"); box.Select(box.Text.Length, 0); Focus(); };
        Draw(Part.All);
    }

    public void Focus() => DispatcherQueue.TryEnqueue(() => box.Focus(FocusState.Programmatic));
    public ModelPicker Picker => picker;
    public void OpenPicker() => picker.ShowAt(model);

    private static Button Round(string glyph, string name, Action act)
    {
        var b = new Button { Content = Look.Glyph(glyph, 18), Style = Look.Style("Round") };
        AutomationProperties.SetName(b, name);
        ToolTipService.SetToolTip(b, name);
        b.Click += (_, _) => act();
        return b;
    }

    private void Draw(Part what)
    {
        if (what.HasFlag(Part.Given))
        {
            given.Visibility = it.Giving.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
            given.Content = it.Giving.Count > 0 ? ChatPage.Given(it.Giving, it.TakeOff) : null;
            if (it.Correcting != correcting) { correcting = it.Correcting; if (correcting is not null) { box.Text = correcting.Replace("\n", "\r"); box.Select(box.Text.Length, 0); Focus(); } }
            fixing.Visibility = correcting is null ? Visibility.Collapsed : Visibility.Visible;
        }
        if ((what & (Part.Model | Part.Chat | Part.Setup)) != 0)
        {
            model.Content = Look.Text(it.Thinks.Label, "Small", 1);
            model.Visibility = it.Thinks.Model.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
            AutomationProperties.SetName(model, "Model, " + it.Thinks.Label);
        }
        if ((what & (Part.Voice | Part.Setup | Part.Model)) != 0)
        {
            talking.Visibility = it.Talking ? Visibility.Visible : Visibility.Collapsed;
            if (it.Talking) model.Visibility = Visibility.Collapsed; else model.Visibility = it.Thinks.Model.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        }
        if ((what & (Part.Voice | Part.Phase | Part.Setup)) != 0)
        {
            var works = it.Phase is Phase.Thinking or Phase.Working or Phase.Speaking;
            (hush.Opacity, hush.IsEnabled) = (works ? 1 : 0, works);
            ((FontIcon)mute.Content).Glyph = Icons.Of[it.Muted ? "mic_off" : "mic"];
            AutomationProperties.SetName(mute, it.Muted ? "Unmute" : "Mute");
            ToolTipService.SetToolTip(mute, it.Muted ? "Unmute" : "Mute");
            box.PlaceholderText = it.Talking ? it.Phase switch { Phase.Thinking => "Thinking", Phase.Working => "Working", Phase.Speaking => "Speaking", _ => it.Muted ? "Muted" : "Listening" } : it.Ready ? "Ask, or say “Eevee”" : "Ask Eevee";
        }
        Buttons();
    }

    private void Buttons()
    {
        var (full, works) = (box.Text.Trim().Length > 0 || it.Giving.Count > 0, it.Writing && !it.Talking && it.Phase != Phase.Listening);
        foreach (var (b, on) in new[] { (send, full), (end, !full && it.Talking), (stop, !full && !it.Talking && works), (talk, !full && !it.Talking && !works) }) b.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
        send.IsEnabled = full;
    }

    private static bool Held(VirtualKey key) => InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);

    private void Key(object _, KeyRoutedEventArgs e)
    {
        if (e.Key == VirtualKey.Enter && !Held(VirtualKey.Shift) && !Held(VirtualKey.Control)) { e.Handled = true; Send(); }
        else if (e.Key == VirtualKey.Escape) { e.Handled = true; if (it.Correcting is not null) it.Correct(null); else if (it.Talking) it.EndTalk(); else if (it.Writing) it.Interrupt(); }
    }

    private void Send()
    {
        if (!send.IsEnabled || it.Setup != Setup.Ready) return;
        var text = box.Text.Replace("\r\n", "\n").Replace('\r', '\n');
        if (it.Type(text)) box.Text = "";
        Focus();
    }

    private async Task Pick()
    {
        var ask = new Microsoft.Windows.Storage.Pickers.FileOpenPicker(XamlRoot.ContentIslandEnvironment.AppWindowId) { SuggestedStartLocation = Microsoft.Windows.Storage.Pickers.PickerLocationId.DocumentsLibrary };
        ask.FileTypeFilter.Add("*");
        it.Give((await ask.PickMultipleFilesAsync()).Select(f => f.Path));
        Focus();
    }

    private void Paste(object _, TextControlPasteEventArgs e)
    {
        DataPackageView all;
        try { all = Clipboard.GetContent(); } catch (System.Runtime.InteropServices.COMException) { return; }
        if (all.Contains(StandardDataFormats.StorageItems)) { e.Handled = true; App.Try(async () => it.Give((await all.GetStorageItemsAsync()).Select(i => i.Path))); return; }
        if (all.Contains(StandardDataFormats.Text) || !all.Contains(StandardDataFormats.Bitmap)) return;
        e.Handled = true;
        App.Try(() => Keep(all));
    }

    private async Task Keep(DataPackageView all)
    {
        try
        {
            using var stream = await (await all.GetBitmapAsync()).OpenReadAsync();
            var image = await (await BitmapDecoder.CreateAsync(stream)).GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
            var folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Eevee", "Files", "Pasted");
            Directory.CreateDirectory(folder);
            var path = Path.Combine(folder, $"Pasted {DateTime.Now:yyyy-MM-dd HH.mm.ss}.png");
            using (var to = new InMemoryRandomAccessStream())
            {
                var made = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, to);
                made.SetSoftwareBitmap(image);
                await made.FlushAsync();
                to.Seek(0);
                using var file = File.Create(path);
                await to.AsStreamForRead().CopyToAsync(file);
            }
            it.Give(new List<string> { path });
        }
        catch (Exception why) when (why is IOException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException) { it.Report("That picture couldn’t be kept."); }
    }
}
