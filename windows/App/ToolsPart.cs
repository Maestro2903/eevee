using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Eevee;

internal static class Parts
{
    public static TextBlock Head(string text) { var t = Look.Text(text, "Strong"); t.Margin = new Thickness(0, 20, 0, 6); AutomationProperties.SetHeadingLevel(t, Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level2); return t; }
    public static Border Card(UIElement inside) => Look.Boxed("Card", inside, new Thickness(16));

    public static Expander Opens(FrameworkElement head, UIElement inside, bool open = false)
    {
        var sheet = new Grid { Children = { head }, MinHeight = 60, Padding = new Thickness(0, 8, 0, 8) };
        head.VerticalAlignment = VerticalAlignment.Center;
        return new Expander { Header = sheet, Content = inside, IsExpanded = open, CornerRadius = new CornerRadius(16), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch };
    }

    public static FrameworkElement Names(string title, string about)
    {
        FrameworkElement all = about.Length == 0 ? Look.Text(title) : Look.Stack(1, Look.Text(title), Look.Text(about, "Small", 3));
        all.VerticalAlignment = VerticalAlignment.Center;
        return all;
    }

    public static Border Row(string title, string about, FrameworkElement control) => Row(title, about.Length == 0 ? null : Look.Text(about, "Small"), control);

    public static Border Row(string title, TextBlock? about, FrameworkElement control)
    {
        if (control is TextBox or ComboBox) { AutomationProperties.SetName(control, title); control.MinWidth = Look.Control; if (control is TextBox) control.Width = Look.Control; }
        var row = Look.Spread(16, (about is null ? Look.Text(title) : Look.Stack(2, Look.Text(title), about), true), (control, false));
        row.MinHeight = 44;
        var box = Look.Boxed("Card", row, new Thickness(16, 8, 16, 8));
        box.Tag = "row";
        return box;
    }

    public static void Gather(StackPanel all)
    {
        var old = all.Children.ToList();
        if (!old.Zip(old.Skip(1)).Any(p => p.First is Border { Tag: "row" } && p.Second is Border { Tag: "row" })) return;
        all.Children.Clear();
        StackPanel? group = null;
        foreach (var e in old)
        {
            if (e is not Border { Tag: "row" } row) { group = null; all.Children.Add(e); continue; }
            if (group is null) { group = new StackPanel(); all.Children.Add(Look.Boxed("Card", group)); }
            else { var line = new Border { Style = Look.Style("Line") }; line.Margin = new Thickness(16, 0, 16, 0); group.Children.Add(line); }
            row.Background = null;
            group.Children.Add(row);
        }
    }

    public static ToggleSwitch Switch(string name, bool on, Action<bool> act)
    {
        var s = new ToggleSwitch { IsOn = on, OnContent = "", OffContent = "", MinWidth = 0, Margin = new Thickness(0, 0, -12, 0) };
        s.Toggled += (_, _) => act(s.IsOn);
        AutomationProperties.SetName(s, name);
        return s;
    }

    public static Button Named(Button b, string name) { AutomationProperties.SetName(b, name); return b; }
}

internal sealed partial class ToolsPart : UserControl
{
    private readonly Assistant it;
    private readonly StackPanel list = new() { Spacing = 4 }, popular = new() { Spacing = 4 }, coders = new() { Spacing = 4 };
    private readonly HashSet<string> open = [];
    private string? drawn;

    public ToolsPart(Assistant it)
    {
        this.it = it;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = Look.Stack(4, new BrowsePart(it), list, popular, Parts.Head("Your home"), Home(), coders, Parts.Head("Custom connector"), Custom());
        Loaded += (_, _) => { it.Changed += Draw; drawn = null; Draw(Part.Tools); it.LookForCoders(); };
        Unloaded += (_, _) => it.Changed -= Draw;
    }

    private async Task Add(IReadOnlyList<Plug> all)
    {
        var runs = all.Where(p => p.Command.Length > 0).ToList();
        if (runs.Count > 0 && !await App.Sure($"Run {string.Join(" and ", runs.Select(p => p.Name))} on this PC?", string.Join("\n\n", runs.Select(p => string.Join("\n", [p.Line, .. p.Sets]))) + "\n\nIt can do anything you can do on this PC. Go on only if you trust it.", "Run and connect")) return;
        it.AddPlugs(all);
    }

    private void Draw(Part what)
    {
        if (!what.HasFlag(Part.Tools)) return;
        var now = string.Join("|", it.Plugs.Select(p => $"{p} {it.Says(p)} {it.StateOf(p)?.State} {string.Join(",", it.StateOf(p)?.Tools ?? [])}"));
        now += $"|{it.CodersReady}{it.CodersWait}{string.Join(",", it.Coders)}";
        if (now == drawn) return;
        drawn = now;
        Agents();
        list.Children.Clear();
        popular.Children.Clear();
        if (it.Plugs.Count > 0) list.Children.Add(Parts.Head("Connected"));
        foreach (var p in it.Plugs) list.Children.Add(Card(p));
        var left = Plug.Known.Where(k => it.Plugs.All(p => p.Name != k.Name)).ToList();
        if (left.Count > 0) popular.Children.Add(Parts.Head("Popular"));
        foreach (var (name, url) in left) popular.Children.Add(Parts.Row(name, "", Parts.Named(Look.Press("Add", () => App.Try(() => Add([Plug.At(name, url)]))), "Add " + name)));
        Parts.Gather(popular);
    }

    private void Agents()
    {
        coders.Children.Clear();
        if (it.Coders.Count == 0) return;
        coders.Children.Add(Parts.Head("Coding agents"));
        foreach (var c in it.Coders) coders.Children.Add(Parts.Row(c.Name, "", c.Here ? Look.Text("On this PC", "Quiet") : Parts.Named(Look.Press("Get", () => App.Web(c.Get)), "Get " + c.Name)));
        if (it.Coders.Any(c => c.Here) || it.CodersReady)
        {
            var act = it.CodersWait ? new ProgressRing { Width = 18, Height = 18 } : (FrameworkElement)(it.CodersReady
                ? Parts.Named(Look.Press("Remove", () => App.Try(async () => { if (await App.Sure("Remove the coding account?", "Coding agents stop working until you set it up again. Your projects stay.", "Remove")) it.SetUpCoders(false); })), "Remove the coding account")
                : Look.Press("Set up", () => it.SetUpCoders(true), true));
            coders.Children.Add(Parts.Row("Account for coding agents", it.CodersReady ? "They work in this Windows account, on a copy of the project you choose. It can’t read your user folder." : "They work in a Windows account of their own, which can’t read your user folder. Windows asks you once.", act));
        }
        Parts.Gather(coders);
    }

    private Expander Card(Plug p)
    {
        var state = it.StateOf(p)?.State ?? "";
        FrameworkElement? act = p.On && (state == "sign_in" || state == "failed" && p.Url.Length > 0) ? Look.Press(state == "sign_in" ? "Sign in" : "Try again", () => it.SignIn(p)) : p.On && state is "" or "starting" or "signing" && p.On ? new ProgressRing { Width = 16, Height = 16 } : null;
        var head = Look.Spread(12, (Look.Stack(1, Look.Text(p.Name), Look.Text(it.Says(p), "Small", 3)), true), (act ?? new Grid(), false), (Parts.Switch(p.Name, p.On, on => it.Turn(p, on)), false));
        var inside = Look.Stack(12, Look.Chosen(string.Join("\n", [p.Line, .. p.Sets]), "Small"));
        foreach (var t in it.StateOf(p)?.Tools ?? [])
        {
            FrameworkElement may = Look.Text("Only reads", "Small");
            if (!t.Reads)
            {
                var pick = new ComboBox { MinWidth = 120 };
                foreach (var n in new[] { "Asks first", "Allowed" }) pick.Items.Add(new ComboBoxItem { Content = n });
                pick.SelectedIndex = p.Allowed.Contains(t.Mark) ? 1 : 0;
                pick.SelectionChanged += (_, _) => it.Allow(p, t, pick.SelectedIndex == 1);
                AutomationProperties.SetName(pick, t.Title);
                may = pick;
            }
            inside.Children.Add(Look.Spread(12, (Look.Stack(1, Look.Text(t.Title), t.About.Length > 0 ? Look.Text(t.About, "Small", 2) : null), true), (may, false)));
        }
        inside.Children.Add(Look.Press($"Remove {p.Name}", () => App.Try(async () => { if (await App.Sure($"Remove {p.Name}?", "Eevee forgets its sign-in too.", "Remove")) it.RemovePlug(p); })));
        var card = Parts.Opens(head, inside, open.Contains(p.Id));
        card.Expanding += (_, _) => open.Add(p.Id);
        card.Collapsed += (_, _) => open.Remove(p.Id);
        return card;
    }

    private static void Tell(TextBlock said, string why) => (said.Text, said.Visibility) = (why, why.Length > 0 ? Visibility.Visible : Visibility.Collapsed);

    private Expander Home()
    {
        var address = new TextBox { Header = "Its address", Text = "http://homeassistant.local:8123" };
        var token = new PasswordBox { Header = "Access token" };
        var said = Look.Text("", "Wrong");
        Tell(said, "");
        var open = Look.Text("Your home network sees this token, because the address isn’t https.", "Small");
        address.TextChanged += (_, _) => { Tell(said, ""); open.Visibility = address.Text.TrimStart().StartsWith("https", StringComparison.OrdinalIgnoreCase) ? Visibility.Collapsed : Visibility.Visible; };
        var go = Look.Press("Connect", () => { try { it.AddPlugs([Plug.Home(address.Text, token.Password)]); token.Password = ""; } catch (SignInProblem e) { Tell(said, e.Message); } }, true);
        return Parts.Opens(Look.Text("Home Assistant"), Look.Stack(12, Look.Text("In Home Assistant, add the integration “Model Context Protocol Server”. Then make a long-lived access token in your profile, under Security.", "Quiet"), address, token, open, said, Look.Side(0, go)));
    }

    private Border Custom()
    {
        var paste = new TextBox { Header = "Server URL, command or JSON", PlaceholderText = "https://mcp.example.com/mcp", AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MaxHeight = 200 };
        var name = new TextBox { Header = "Name", PlaceholderText = "What you’ll call it" };
        var said = Look.Text("", "Wrong");
        Tell(said, "");
        paste.TextChanged += (_, _) => Tell(said, "");
        var go = Look.Press("Connect", () => App.Try(async () =>
        {
            try { var all = Plug.Read(paste.Text.Replace('\r', '\n'), name.Text); var before = it.Plugs.Count; await Add(all); if (it.Plugs.Count > before) (paste.Text, name.Text) = ("", ""); } catch (SignInProblem e) { Tell(said, e.Message); }
        }), true);
        return Parts.Card(Look.Stack(12, paste, name, said, Look.Side(0, go)));
    }
}

internal sealed partial class SkillsPart : UserControl
{
    private readonly Assistant it;
    private readonly StackPanel all = new() { Spacing = 4 };
    private string drawn = "";

    public SkillsPart(Assistant it)
    {
        this.it = it;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = all;
        Loaded += (_, _) => { it.Changed += Draw; drawn = ""; Draw(Part.Tools); };
        Unloaded += (_, _) => it.Changed -= Draw;
    }

    private void Draw(Part what)
    {
        if (!what.HasFlag(Part.Tools)) return;
        var now = $"{string.Join("|", it.Skills)} {it.Shaping} {it.SkillProblem}";
        if (now == drawn) return;
        drawn = now;
        all.Children.Clear();
        if (it.Shaping is { } one) { Shape(one); return; }
        foreach (var s in it.Skills)
            all.Children.Add(Parts.Row(s.Name, s.About, Look.Side(4, Look.Icon("edit", $"Edit {s.Name}", () => it.Shape(s)), Look.Icon("delete", $"Delete {s.Name}", () => App.Try(async () => { if (await App.Sure($"Delete “{s.Name}”?", "Its folder goes to the Recycle Bin.", "Delete")) it.Remove(s); })), Parts.Switch(s.Name, s.On, on => it.Turn(s, on)))));
        var make = Look.Side(8, Look.Press("New skill", () => it.Shape(Skill.Empty), true), Look.Press("Import", () => App.Try(Import)));
        make.Margin = new Thickness(0, 8, 0, 0);
        all.Children.Add(make);
        if (it.SkillProblem is { } why) all.Children.Add(Look.Text(why, "Wrong"));
        var ideas = Skill.Ideas.Where(i => it.Skills.All(s => s.Name != i.Name)).ToList();
        if (ideas.Count > 0) all.Children.Add(Parts.Head("Ideas"));
        foreach (var i in ideas) all.Children.Add(Parts.Row(i.Name, i.About, Parts.Named(Look.Press("View", () => it.Shape(i)), "View " + i.Name)));
        all.Children.Add(Parts.Head("Import from GitHub"));
        Parts.Gather(all);
        var link = new TextBox { PlaceholderText = "https://github.com/…" };
        AutomationProperties.SetName(link, "Link to a folder with a SKILL.md");
        all.Children.Add(Parts.Card(Look.Spread(8, (link, true), (Look.Press("Import", () => { if (link.Text.Trim().Length > 0) it.FetchSkill(link.Text); }), false))));
    }

    private async Task Import()
    {
        var ask = new Microsoft.Windows.Storage.Pickers.FileOpenPicker(XamlRoot.ContentIslandEnvironment.AppWindowId);
        foreach (var kind in new[] { ".md", ".txt" }) ask.FileTypeFilter.Add(kind);
        if (await ask.PickSingleFileAsync() is { } file) it.BringSkill(file.Path);
    }

    private void Shape(Skill one)
    {
        var name = new TextBox { Header = "Name", PlaceholderText = "Weekly report", Text = one.Name };
        var about = new TextBox { Header = "When to use it", PlaceholderText = "When I ask for my weekly report", Text = one.About };
        var how = new TextBox { Header = "How to do it", Text = one.How.Replace("\n", "\r"), AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 220 };
        Skill Typed() => one with { Name = name.Text.Trim(), About = about.Text.Trim(), How = how.Text.Replace("\r\n", "\n").Replace('\r', '\n') };
        var save = Look.Press(one.Id.Length == 0 ? "Add skill" : "Save", () => { drawn = ""; it.Save(Typed()); }, true);
        save.IsEnabled = one.Ready;
        foreach (var b in new[] { name, about, how }) b.TextChanged += (_, _) => save.IsEnabled = Typed().Ready;
        all.Children.Add(Parts.Card(Look.Stack(14, name, about, how, it.SkillProblem is { } why ? Look.Text(why, "Wrong") : null, Look.Side(8, save, Look.Press("Cancel", () => it.Shape(null))))));
    }
}

internal sealed partial class MessagesPart : UserControl
{
    private readonly Assistant it;
    private readonly StackPanel chats = new() { Spacing = 4 }, news = new() { Spacing = 4 };
    private bool warned;
    private string drawn = "";

    public MessagesPart(Assistant it)
    {
        this.it = it;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = Look.Stack(4, chats, Parts.Head("New messages"), news);
        Loaded += (_, _) => { it.Changed += Draw; drawn = ""; Draw(Part.Tools); };
        Unloaded += (_, _) => it.Changed -= Draw;
    }

    private void Draw(Part what)
    {
        if (!what.HasFlag(Part.Tools)) return;
        var now = $"{it.WhatsApp} {it.Instagram} {it.News} {it.NewsGroups} {it.NewsAsks} {it.NewsInstagram} {it.Explicit} {warned} {warnedInstagram} {it.InstagramBusy}";
        if (now == drawn) return;
        drawn = now;
        chats.Children.Clear();
        foreach (var one in new[] { Parts.Card(WhatsApp()), Parts.Card(Instagram()) }) { one.Tag = "row"; chats.Children.Add(one); }
        Parts.Gather(chats);
        news.Children.Clear();
        var how = new ComboBox { MinWidth = Look.Control };
        foreach (var (id, name) in Assistant.NewsKinds) how.Items.Add(new ComboBoxItem { Content = name, Tag = id });
        how.SelectedIndex = Math.Max(0, Assistant.NewsKinds.ToList().FindIndex(k => k.Id == it.News));
        how.SelectionChanged += (_, _) => { if (how.SelectedItem is ComboBoxItem { Tag: string id }) it.News = id; };
        news.Children.Add(Parts.Row("Tell me when one arrives", it.News == "off" ? "" : "Codes are never read out." + (it.Ring.Speech == Service.ThisPC ? "" : $" What’s read aloud goes to {it.Ring.Speech.Name}."), how));
        if (it.News != "off")
        {
            news.Children.Add(Parts.Row("Include groups", "Not muted or archived ones.", Parts.Switch("Include groups", it.NewsGroups, on => it.NewsGroups = on)));
            news.Children.Add(Parts.Row("Ask how to answer", "Nice, like me, or blunt.", Parts.Switch("Ask how to answer", it.NewsAsks, on => it.NewsAsks = on)));
            if (it.Instagram.Connected) news.Children.Add(Parts.Row("Check Instagram too", "Every 15 to 20 minutes. Riskier for your account.", Parts.Switch("Check Instagram too", it.NewsInstagram, on => it.NewsInstagram = on)));
        }
        news.Children.Add(Parts.Row("Explicit replies", "Adds a mood that swears.", Parts.Switch("Explicit replies", it.Explicit, on => it.Explicit = on)));
        Parts.Gather(news);
    }

    private bool warnedInstagram;

    private StackPanel Instagram()
    {
        var i = it.Instagram;
        var act = i.Connected ? Look.Press("Disconnect", () => App.Try(async () => { if (await App.Sure("Disconnect Instagram?", "Eevee can’t read or send messages there until you sign in again.", "Disconnect")) it.DisconnectInstagram(); }))
            : it.InstagramBusy ? new ProgressRing { Width = 18, Height = 18 } : warnedInstagram ? Look.Press("Cancel", () => { warnedInstagram = false; Draw(Part.Tools); }) : (FrameworkElement)Look.Press("Connect", () => { warnedInstagram = true; Draw(Part.Tools); });
        var head = Look.Spread(16, (Parts.Names("Instagram", i.Connected && i.Name.Length > 0 ? "@" + i.Name : i.Problem), true), (act, false));
        return i.Connected || !warnedInstagram ? Look.Stack(0, head) : Look.Stack(12, head, Look.Text("This isn’t an official Instagram app. Instagram can lock or ban accounts that use one, and Eevee can’t undo that. You sign in on Instagram’s own page, so Eevee never sees your password.", "Quiet"),
            Look.Side(0, Look.Press("I understand, sign in", () => { warnedInstagram = false; new InstagramWindow(it.ConnectInstagram).Activate(); Draw(Part.Tools); }, true)));
    }

    private StackPanel WhatsApp()
    {
        var w = it.WhatsApp;
        var waits = w.Asked || w.Code.Length > 0;
        var act = w.Connected || w.Linked && w.Problem.Length == 0 ? Look.Press("Disconnect", () => App.Try(async () => { if (await App.Sure("Disconnect WhatsApp?", "To connect again, you’d scan the code with your phone again.", "Disconnect")) it.DisconnectWhatsApp(); }))
            : warned || waits ? Look.Press("Cancel", () => { warned = false; it.DisconnectWhatsApp(); Draw(Part.Tools); }) : Look.Press("Connect", () => { warned = true; Draw(Part.Tools); });
        var head = Look.Spread(16, (Parts.Names("WhatsApp", w.Connected ? w.Name : w.Linked && w.Problem.Length == 0 ? "Connecting" : w.Problem), true), (act, false));
        if (w.Connected || w.Linked && w.Problem.Length == 0) return Look.Stack(0, head);
        if (w.Code.Length > 0) return Look.Stack(16, head, Look.Side(20, PhonePart.Square(w.Code, 190, "Code to scan with WhatsApp on your phone"), Look.Stack(8, Look.Text("On your phone", "Strong"), Look.Text("1. Open WhatsApp\n2. Go to Settings, Linked devices\n3. Choose Link a device\n4. Point it at this code"))));
        if (w.Asked && w.Problem.Length == 0) return Look.Stack(12, head, Look.Side(10, new ProgressRing { Width = 18, Height = 18 }, Look.Text("Asking WhatsApp for a code", "Quiet")));
        return warned ? Look.Stack(12, head, Look.Text("This isn’t an official WhatsApp app. WhatsApp can restrict or ban accounts that use one, and Eevee can’t undo that. It never sends without your yes, and at most 30 messages an hour."), Look.Side(0, Look.Press("I understand, show the code", () => { warned = false; it.ConnectWhatsApp(); }, true))) : Look.Stack(0, head);
    }
}

internal sealed partial class VocabularyPart : UserControl
{
    public VocabularyPart(Assistant it)
    {
        var rows = Look.Stack(0);
        var meant = new TextBox { PlaceholderText = "How it’s written" };
        var heard = new TextBox { PlaceholderText = "How Eevee hears it, if it gets it wrong" };
        AutomationProperties.SetName(meant, "How it’s written");
        AutomationProperties.SetName(heard, "How Eevee hears it");
        var add = Look.Press("Add", () => { it.Learn(meant.Text, heard.Text); (meant.Text, heard.Text) = ("", ""); });
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = Parts.Card(Look.Stack(12, rows, Look.Spread(8, (meant, true), (heard, true), (add, false))));
        void Draw(Part what)
        {
            if (!what.HasFlag(Part.Tools)) return;
            rows.Children.Clear();
            foreach (var w in it.Vocabulary) rows.Children.Add(Look.Spread(8, (Look.Text(w.Heard.Length > 0 ? $"{w.Meant}, heard as {w.Heard}" : w.Meant), true), (Look.Icon("delete", $"Forget {w.Meant}", () => it.Forget(w)), false)));
        }
        Loaded += (_, _) => { it.Changed += Draw; Draw(Part.Tools); };
        Unloaded += (_, _) => it.Changed -= Draw;
    }
}
