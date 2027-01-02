using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Eevee;

internal sealed partial class SettingsPage : UserControl
{
    private readonly Assistant it;
    private readonly MainWindow window;
    private readonly StackPanel facts = new() { Spacing = 0 }, used = new() { Spacing = 10 };
    private readonly TextBlock sum = Look.Text("", "Title");
    private readonly Dictionary<Service, TextBlock> states = [];
    private readonly ComboBox mind = new() { MinWidth = 180 }, speech = new() { MinWidth = 180 };
    private readonly TextBlock main = Look.Text("", "Small"), work = Look.Text("", "Small");
    private readonly Button usual;
    private bool filling;

    public ScrollViewer Scroll { get; }

    public SettingsPage(Assistant it, MainWindow window, Prefs prefs)
    {
        (this.it, this.window) = (it, window);

        var name = new TextBox { Text = it.Name, PlaceholderText = "Your name", MinWidth = 200 };
        name.LostFocus += (_, _) => it.Name = name.Text;
        var calls = new TextBox { Text = it.CallsYou, PlaceholderText = "Nothing", MinWidth = 200 };
        calls.LostFocus += (_, _) => it.CallsYou = calls.Text;
        var theme = Pick("Theme", [("system", "System"), ("light", "Light"), ("dark", "Dark")], prefs.Text("theme", "system"), window.Theme);
        var english = Pick("English", [("en-IN", "India"), ("en-GB", "United Kingdom"), ("en-US", "United States"), ("en-AU", "Australia")], it.English, e => it.English = e);

        mind.SelectionChanged += (_, _) => { if (!filling && mind.SelectedItem is ComboBoxItem { Tag: Service s }) it.Ring.Use(s); };
        speech.SelectionChanged += (_, _) => { if (!filling && speech.SelectedItem is ComboBoxItem { Tag: Service s }) it.Ring.Use(s); };
        AutomationProperties.SetName(mind, "AI provider");
        AutomationProperties.SetName(speech, "Voice provider");
        var change = new Button { Content = "Change", Flyout = new ModelPicker(it, it.Ring.Choose) };
        AutomationProperties.SetName(change, "Change the default model");
        var longer = new Button { Content = "Change", Flyout = new ModelPicker(it, (s, m) => it.Ring.SetWork(s, m)) };
        AutomationProperties.SetName(longer, "Change the model for background tasks");
        usual = Look.Press("Reset", () => it.Ring.SetWork(null, ""));

        var learns = new ToggleSwitch { IsOn = it.Learns, OnContent = "", OffContent = "", MinWidth = 0 };
        learns.Toggled += (_, _) => it.Learns = learns.IsOn;
        AutomationProperties.SetName(learns, "Learn from chats");

        var all = Look.Stack(4,
            Look.Text("Settings", "Title"),
            Head("You"), Row("Name", "", name), Row("What Eevee calls you", "", calls), Row("Your English", "So names and words are spelled your way.", english),
            Head("Models"), Row("AI provider", "", mind), Row("Default model", main, change), Row("Background tasks", work, Look.Side(8, usual, longer)),
            Head("AI providers"), Keys(Service.Minds),
            Head("Voice"), Row("Voice provider", "", speech), Keys(Service.Speakers),
            Head("Memory"), Row("Learn from chats", "", learns), Look.Boxed("Card", facts, new Thickness(16, 6, 16, 6)),
            Head("Usage"), Look.Boxed("Card", Look.Stack(14, sum, used), Look.All(16)),
            Head("Look"), Row("Theme", "", theme),
            Head("About"), Row("Eevee", "Version " + (typeof(SettingsPage).Assembly.GetName().Version?.ToString(3) ?? ""), Look.Side(8, Look.Press("Log", () => App.Show(Path.Combine(App.Folder, "Logs"))), Look.Press("GitHub", () => App.Web("https://github.com/Maestro2903/eevee")))));
        (all.MaxWidth, all.Padding) = (820, new Thickness(24, 20, 24, 48));
        Content = Scroll = new ScrollViewer { Content = all };

        Loaded += (_, _) => { it.AskSpending(); _ = it.Ring.Stock(); };
        it.Changed += Draw;
        Draw(Part.All);
    }

    private static TextBlock Head(string text) { var t = Look.Text(text, "Strong"); t.Margin = new Thickness(2, 24, 0, 6); AutomationProperties.SetHeadingLevel(t, Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level2); return t; }
    private static Border Row(string title, string about, FrameworkElement control) => Row(title, about.Length == 0 ? null : Look.Text(about, "Small"), control);

    private static Border Row(string title, TextBlock? about, FrameworkElement control)
    {
        if (control is TextBox or ComboBox) AutomationProperties.SetName(control, title);
        var row = Look.Spread(16, (about is null ? Look.Text(title) : Look.Stack(1, Look.Text(title), about), true), (control, false));
        row.MinHeight = 36;
        return Look.Boxed("Card", row, new Thickness(16, 10, 16, 10));
    }

    private static ComboBox Pick(string title, (string Id, string Name)[] all, string now, Action<string> act)
    {
        var box = new ComboBox { MinWidth = 180 };
        AutomationProperties.SetName(box, title);
        foreach (var (id, name) in all) box.Items.Add(new ComboBoxItem { Content = name, Tag = id });
        box.SelectedIndex = Math.Max(0, Array.FindIndex(all, a => a.Id == now));
        box.SelectionChanged += (_, _) => { if (box.SelectedItem is ComboBoxItem { Tag: string id }) act(id); };
        return box;
    }

    private StackPanel Keys(IReadOnlyList<Service> services) => Look.Stack(4, [.. services.Select(s =>
    {
        states[s] = Look.Text("", "Quiet", 1);
        var head = Look.Spread(14, (Look.Logo(s), false), (Look.Stack(1, Look.Text(s.Name), Look.Text(s.About, "Small", 2)), true), (states[s], false));
        head.Padding = new Thickness(0, 10, 8, 10);
        return (UIElement)new Expander { Header = head, Content = new KeyBox(it.Ring, s), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch };
    })]);

    private void Draw(Part what)
    {
        if (what.HasFlag(Part.Model))
        {
            filling = true;
            Fill(mind, [.. Service.Minds.Where(s => it.Ring.Works(s) || s == it.Ring.Mind)], it.Ring.Mind);
            Fill(speech, [.. Service.Speakers.Where(s => it.Ring.Works(s) || s == it.Ring.Speech)], it.Ring.Speech);
            foreach (var (s, text) in states) text.Text = it.Ring.Works(s) ? "Connected" : "";
            main.Text = it.Ring.Pick(it.Ring.Mind) is { Length: > 0 } m ? Model.Short(m) : $"Automatic, with {it.Ring.Mind.Name}";
            work.Text = it.Ring.Work is { } w ? $"{Model.Short(w.Model)}, with {w.Service.Name}" : "Automatic";
            usual.Visibility = it.Ring.Work is null ? Visibility.Collapsed : Visibility.Visible;
            filling = false;
        }
        if (what.HasFlag(Part.Memory))
        {
            facts.Children.Clear();
            if (it.Facts.Count == 0) { var none = Look.Text("Nothing remembered yet.", "Quiet"); none.Margin = new Thickness(0, 10, 0, 10); facts.Children.Add(none); }
            foreach (var f in it.Facts) { var row = Look.Spread(8, (Look.Chosen(f.Text), true), (Look.Icon("\uE74D", "Forget this", () => it.Forget(f)), false)); row.Padding = new Thickness(0, 4, 0, 4); facts.Children.Add(row); }
            if (it.Facts.Count > 0) { var every = Look.Press("Forget everything", () => App.Try(async () => { if (await window.Sure("Forget everything?", "Eevee loses all it has learned about you. You can’t undo this.", "Forget")) it.ForgetEverything(); })); every.Margin = new Thickness(0, 8, 0, 8); facts.Children.Add(every); }
        }
        if (what.HasFlag(Part.Spending)) Spend();
    }

    private static void Fill(ComboBox box, IReadOnlyList<Service> all, Service now)
    {
        var want = all.ToList();
        if (!want.SequenceEqual(box.Items.OfType<ComboBoxItem>().Select(i => (Service)i.Tag))) { box.Items.Clear(); foreach (var s in want) box.Items.Add(new ComboBoxItem { Content = s.Name, Tag = s }); }
        box.SelectedIndex = want.IndexOf(now);
    }

    private void Spend()
    {
        used.Children.Clear();
        var s = it.Spending ?? [];
        var rows = s.Objects("rows");
        static string Dollars(double d) => d > 0 && d < 0.01 ? "under $0.01" : d.ToString("$0.00", CultureInfo.InvariantCulture);
        var whole = rows.Sum(r => r.Number("cost") ?? 0);
        sum.Text = Dollars(whole);
        if (rows.Count == 0) { used.Children.Add(Look.Text("Nothing used yet", "Quiet")); return; }
        used.Children.Add(Look.Text("In the last 30 days. An estimate from public prices. The bills are the final word.", "Small"));
        var names = s.Objects("models").ToDictionary(m => m.Text("id"), m => m.Text("name"));
        foreach (var g in rows.GroupBy(r => r.Text("model")).Select(g => (g.Key, Cost: g.Sum(r => r.Number("cost") ?? 0))).OrderByDescending(g => g.Cost).Take(8))
        {
            var bar = new ProgressBar { Maximum = Math.Max(1e-9, whole), Value = g.Cost };
            AutomationProperties.SetName(bar, names.GetValueOrDefault(g.Key, g.Key));
            used.Children.Add(Look.Stack(4, Look.Spread(8, (Look.Text(names.GetValueOrDefault(g.Key, g.Key), "Body", 1), true), (Look.Text(Dollars(g.Cost), "Quiet"), false)), bar));
        }
    }
}
