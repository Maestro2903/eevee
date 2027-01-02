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
    private readonly ComboBox mind = new() { MinWidth = Look.Control }, speech = new() { MinWidth = Look.Control }, voice = new() { MinWidth = Look.Control };
    private readonly TextBlock main = Look.Text("", "Small"), work = Look.Text("", "Small");
    private readonly Button usual;
    private readonly StackPanel accounts = new() { Spacing = 4 };
    private readonly StackPanel list = new() { Spacing = 1, Padding = new Thickness(12, 12, 8, 12) }, sheet = Look.Sheet(20);
    private readonly TextBlock heading = Look.Text("", "Title");
    private readonly Dictionary<string, Line> lines = [];
    private readonly ColumnDefinition left = new() { Width = new GridLength(220) };
    private readonly Dictionary<string, StackPanel> made = [];
    private readonly (string Id, string Title, string Icon, Func<UIElement?[]> Make)[] parts;
    private bool filling;

    public void Show(string part) { if (parts.Any(p => p.Id == part)) Fill(part); }

    private void Fill(string id)
    {
        var (_, title, _, make) = parts.First(p => p.Id == id);
        if (!made.TryGetValue(id, out var page)) { made[id] = page = Look.Stack(10, make()); Parts.Gather(page); foreach (var t in page.Children.OfType<TextBlock>()) t.Margin = new Thickness(0, 20, 0, 0); Draw(Part.All); }
        foreach (var (at, line) in lines) line.On = at == id;
        heading.Text = title;
        sheet.Children.Clear();
        sheet.Children.Add(heading);
        sheet.Children.Add(page);
        Scroll.ChangeView(null, 0, null, true);
    }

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

        var learns = Switch("Learn from chats", it.Learns, on => it.Learns = on);
        var wakes = Switch("Answer to “Eevee”", it.Wakes, on => it.Wakes = on);
        var aloud = Switch("Answer out loud", it.AnswersAloud, on => it.AnswersAloud = on);
        var starts = Switch("Start with Windows", Starts.On, on => Starts.On = on);
        var stays = Switch("Keep running when closed", prefs.Yes("stays", true), on => prefs.Set("stays", on));
        var shortcut = Pick("Shortcut to talk", [.. Tray.Shortcuts.Select(s => (s.Name, s.Name)), ("", "None")], prefs.Text("shortcut", Tray.Shortcuts[0].Name), s => { prefs.Hold("shortcut", s); App.Shortcut(); });
        ComboBox Keys_(string title, string kept, IReadOnlyList<(string Name, uint With, uint Key)> from, Action then) => Pick(title, [.. from.Select(s => (s.Name, s.Name)), ("", "None")], prefs.Text(kept, from[0].Name), s => { prefs.Hold(kept, s); then(); });
        var writing = Keys_("Write what I say, in any app", "dictationKeys", Tray.Writing, () => App.Dictating?.Shortcut());
        var selecting = Keys_("Change or explain the selected text", "selectKeys", Tray.Selecting, () => App.Selected?.Shortcut());
        var circling = Keys_("Circle something to ask about", "circleKeys", Tray.Circling, () => App.Reach?.Board?.Shortcut(prefs));
        var tidies = Switch("Tidy what I say with AI", prefs.Yes("dictationTidies"), on => prefs.Set("dictationTidies", on));
        var captions = Switch("Show what’s said on screen", it.Captions, on => it.Captions = on);
        var shares = Switch("Leave the microphone to other apps", it.SharesMic, on => it.SharesMic = on);
        var expects = Switch("Expect names I use", it.ExpectsNames, on => it.ExpectsNames = on);
        var lid = Switch("Stay awake with the lid closed", prefs.Yes("lidAwake"), on => { prefs.Set("lidAwake", on); App.KeepAwake(); });
        voice.SelectionChanged += (_, _) => { if (!filling && voice.SelectedItem is ComboBoxItem { Tag: string id }) it.Voice = id; };
        AutomationProperties.SetName(voice, "Voice");

        parts =
        [
            ("general", "General", "settings", () => [Row("Name", "", name), Row("What Eevee calls you", "", calls), Row("Your English", "So names and words are spelled your way.", english),
                new UpdatesPart(), Head("App"), Row("Start with Windows", "", starts), Row("Keep running when closed", "So it can hear its name. Quit from the icon by the clock.", stays), Lid.Here || App.Demo ? Row("Stay awake with the lid closed", "Stops at 20% battery. Don’t put it in a bag like this.", lid) : null, Row("Help", "", Look.Side(8, Look.Press("Log", () => App.Show(Path.Combine(App.Folder, "Logs"))), Look.Press("GitHub", () => App.Web("https://github.com/Maestro2903/eevee"))))]),
            ("look", "Appearance", "paint_brush", () => [new LookPart(prefs, theme)]),
            ("shortcuts", "Shortcuts", "keyboard", () => [new ShortcutsPart(Row("Talk to Eevee, or stop", "", shortcut), Row("Write what I say, in any app", "Hold it while you speak, or press it once to start and once to stop.", writing), Row("Change or explain the selected text", "", selecting), Row("Circle something to ask about", "", circling))]),
            ("keys", "Models and keys", "key", () => [Row("AI provider", "", mind), Row("Default model", main, change), Row("Background tasks", work, Look.Side(8, usual, longer)), Head("AI providers"), Keys(Service.Minds), Head("Where keys are kept"), new VaultPart(it)]),
            ("voice", "Voice", "device_eq", () => [Row("Voice provider", "", speech), Row("Voice", "", voice), Row("Answer to “Eevee”", "The name is heard on this PC. What you say after it goes to your voice provider.", wakes), Row("Answer out loud", "To its name, and when something is done.", aloud), Row("Show what’s said on screen", "", captions), Row("Leave the microphone to other apps", "While another app listens, Eevee doesn’t hear its name.", shares),
                Head("Writing what you say"), Row("Tidy it with AI", "Your words are sent to your AI provider, and appear about a second later.", tidies), Head("Voice providers"), Keys(Service.Speakers), Head("Names and words"), Row("Expect names I use", "People you message, music you play, and your folders. Sent to your providers while you talk.", expects), new VocabularyPart(it)]),
            ("phone", "Phone", "phone", () => [new PhonePart(it)]),
            ("accounts", "Accounts", "account", () => [new GooglePart(it), accounts, new MessagesPart(it)]),
            ("tools", "Connectors", "plug_connected", () => [new ToolsPart(it), Head("Other computers"), new ComputersPart(it)]),
            ("skills", "Skills", "skill", () => [new SkillsPart(it)]),
            ("memory", "Memory", "brain", () => [Row("Learn from chats", "", learns), Look.Boxed("Card", facts, new Thickness(16, 8, 8, 8)), Head("Files"), new FilesPart(it), Head("Backup"), new BackupPart(it)]),
            ("spending", "Usage", "usage", () => [Look.Boxed("Card", Look.Stack(14, sum, used), Look.All(16))]),
            ("privacy", "Privacy", "shield", () => [new PrivacyPart(it)]),
        ];
        foreach (var (id, title, icon, _) in parts)
        {
            list.Children.Add(lines[id] = new Line(icon, title, () => Fill(id)));
            if (id is "shortcuts" or "voice" or "tools") lines[id].Margin = new Thickness(0, 0, 0, 12);
            ToolTipService.SetToolTip(lines[id], title);
        }
        Scroll = Look.Scroll(sheet);
        var all = new Grid { ColumnDefinitions = { left, new ColumnDefinition() } };
        Grid.SetColumn(Scroll, 1);
        all.Children.Add(new ScrollViewer { Content = list, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden });
        all.Children.Add(Scroll);
        SizeChanged += (_, e) => left.Width = new GridLength(e.NewSize.Width < 680 ? 62 : 220);
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        VerticalContentAlignment = VerticalAlignment.Stretch;
        Content = all;
        Fill("general");

        Loaded += (_, _) => { it.AskSpending(); _ = it.Ring.Stock(); _ = it.LoadVoices(); };
        it.Changed += Draw;
        Draw(Part.All);
    }

    private static TextBlock Head(string text) => Parts.Head(text);
    private static Border Row(string title, string about, FrameworkElement control) => Parts.Row(title, about, control);
    private static Border Row(string title, TextBlock? about, FrameworkElement control) => Parts.Row(title, about, control);
    private static ToggleSwitch Switch(string name, bool on, Action<bool> act) => Parts.Switch(name, on, act);

    private void Voices()
    {
        voice.Items.Clear();
        foreach (var v in it.Voices) voice.Items.Add(new ComboBoxItem { Content = v.About.Length > 0 ? $"{v.Name}, {v.About}" : v.Name, Tag = v.Id });
        voice.SelectedIndex = it.Voices.ToList().FindIndex(v => v.Id == it.Voice);
    }

    private static ComboBox Pick(string title, (string Id, string Name)[] all, string now, Action<string> act)
    {
        var box = new ComboBox { MinWidth = Look.Control };
        AutomationProperties.SetName(box, title);
        foreach (var (id, name) in all) box.Items.Add(new ComboBoxItem { Content = name, Tag = id });
        box.SelectedIndex = Math.Max(0, Array.FindIndex(all, a => a.Id == now));
        box.SelectionChanged += (_, _) => { if (box.SelectedItem is ComboBoxItem { Tag: string id }) act(id); };
        return box;
    }

    private StackPanel Keys(IReadOnlyList<Service> services) => Look.Stack(4, [.. services.Select(s =>
    {
        if (s == Service.ThisPC) return (UIElement)Row(s.Name, s.About, Look.Text(""));
        states[s] = Look.Text("", "Quiet", 1);
        var head = Look.Spread(14, (Look.Logo(s), false), (Look.Stack(1, Look.Text(s.Name), Look.Text(s.About, "Small", 2)), true), (states[s], false));
        return (UIElement)Parts.Opens(head, new KeyBox(it.Ring, s, s == Service.OpenRouter ? it.SignInToOpenRouter : s == Service.ChatGPT ? it.SignInToChatGPT : null));
    })]);

    private void Draw(Part what)
    {
        if (what.HasFlag(Part.Model))
        {
            filling = true;
            Fill(mind, Service.Minds.Where(s => it.Ring.Works(s) || s == it.Ring.Mind).ToList(), it.Ring.Mind);
            Fill(speech, Service.Speakers.Where(s => it.Ring.Works(s) || s == it.Ring.Speech).ToList(), it.Ring.Speech);
            Voices();
            foreach (var (s, text) in states) text.Text = it.Ring.Works(s) ? "Connected" : "";
            main.Text = it.Ring.Pick(it.Ring.Mind) is { Length: > 0 } m ? Model.Short(m) : $"Automatic, with {it.Ring.Mind.Name}";
            work.Text = it.Ring.Work is { } w ? $"{Model.Short(w.Model)}, with {w.Service.Name}" : "Automatic";
            usual.Visibility = it.Ring.Work is null ? Visibility.Collapsed : Visibility.Visible;
            filling = false;
        }
        if ((what & (Part.Mail | Part.Music | Part.Google)) != 0)
        {
            accounts.Children.Clear();
            if (it.Google is null) accounts.Children.Add(Row("Gmail only", it.HasMail ? it.MailAddress : "", it.HasMail ? Look.Press("Disconnect", it.DisconnectMail) : Look.Press("Connect", () => it.Go(new Place.Mail()))));
            accounts.Children.Add(Row("Spotify", it.HasSpotify ? "Connected" : "", it.HasSpotify ? Look.Press("Disconnect", it.DisconnectSpotify) : Look.Press("Connect", it.ConnectSpotify)));
            Parts.Gather(accounts);
        }
        if (what.HasFlag(Part.Memory))
        {
            facts.Children.Clear();
            if (it.Facts.Count == 0) { var none = Look.Text("Nothing remembered yet.", "Quiet"); none.Margin = new Thickness(0, 10, 0, 10); facts.Children.Add(none); }
            foreach (var f in it.Facts) { var row = Look.Spread(8, (Look.Chosen(f.Text), true), (Look.Icon("delete", "Forget this", () => it.Forget(f)), false)); row.Padding = new Thickness(0, 4, 0, 4); facts.Children.Add(row); }
            if (it.Facts.Count > 0) { var every = Look.Press("Forget everything", () => App.Try(async () => { if (await window.Sure("Forget everything?", "Eevee loses all it has learned about you. You can’t undo this.", "Forget")) it.ForgetEverything(); })); every.Margin = new Thickness(0, 8, 0, 8); facts.Children.Add(every); }
        }
        if (what.HasFlag(Part.Spending)) Spend();
    }

    private static void Fill(ComboBox box, List<Service> all, Service now)
    {
        if (!all.SequenceEqual(box.Items.OfType<ComboBoxItem>().Select(i => (Service)i.Tag))) { box.Items.Clear(); foreach (var s in all) box.Items.Add(new ComboBoxItem { Content = s.Name, Tag = s }); }
        box.SelectedIndex = all.IndexOf(now);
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
