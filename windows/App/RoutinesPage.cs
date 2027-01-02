using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace Eevee;

internal sealed partial class RoutinesPage : UserControl
{
    private readonly Assistant it;
    private readonly StackPanel all = new() { Spacing = 12, MaxWidth = 820, Padding = new Thickness(24, 20, 24, 48) };
    private readonly TextBox words = new() { PlaceholderText = "Every Friday at 5, sum up my week" };
    private readonly HashSet<string> open = [];
    private RoutineEditor? editor;

    public RoutinesPage(Assistant it)
    {
        this.it = it;
        AutomationProperties.SetName(words, "Describe a routine");
        words.KeyDown += (_, e) => { if (e.Key == Windows.System.VirtualKey.Enter) it.DraftRoutine(words.Text); };
        Content = new ScrollViewer { Content = all };
        Loaded += (_, _) => { it.Changed += Draw; it.AskRoutines(); Draw(Part.Routines); };
        Unloaded += (_, _) => it.Changed -= Draw;
    }

    private void Draw(Part what)
    {
        if ((what & (Part.Routines | Part.Tools)) == 0) return;
        if (it.Editing is { } now && editor is not null && editor.Of == now.Id && all.Children.Contains(editor)) { editor.Problem(it.RoutineProblem); return; }
        (words.Parent as Panel)?.Children.Remove(words);
        all.Children.Clear();
        editor = it.Editing is { } one ? new RoutineEditor(it, one) : null;
        all.Children.Add(Look.Spread(8, (Look.Text("Routines", "Title"), true), (Look.Press("New routine", () => it.Edit(Routine.New())), false)));
        if (editor is not null && editor.Of.Length == 0) { words.Text = ""; all.Children.Add(editor); return; }
        if (editor is null)
        {
            var make = Look.Press("Create", () => it.DraftRoutine(words.Text), true);
            make.IsEnabled = !it.Drafting;
            all.Children.Add(Look.Spread(8, (words, true), (it.Drafting ? new ProgressRing { Width = 20, Height = 20 } : make, false)));
            if (it.RoutineProblem is { } why) all.Children.Add(Look.Text(why, "Wrong"));
        }
        foreach (var (name, items) in Routine.Grouped(it.Routines))
        {
            if (name.Length > 0) { var head = Look.Text(name, "Strong"); head.Margin = new Thickness(2, 12, 0, 0); all.Children.Add(head); }
            foreach (var r in items) all.Children.Add(editor is not null && editor.Of == r.Id ? editor : Card(r));
        }
        if (editor is null) Watching();
        var left = Routine.Ideas.Where(i => it.Routines.All(r => r.Name != i.Name)).ToList();
        if (editor is not null || left.Count == 0) return;
        var ideas = Look.Text("Ideas", "Strong");
        ideas.Margin = new Thickness(2, 12, 0, 0);
        all.Children.Add(ideas);
        foreach (var i in left) { var b = new Button { Style = Look.Style("Row"), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left, Content = Look.Stack(2, Look.Text(i.Name), Look.Text(i.What, "Small", 2)) }; b.Click += (_, _) => it.Edit(i); all.Children.Add(b); }
    }

    private void Watching()
    {
        var head = Look.Text("Tell me when", "Strong");
        head.Margin = new Thickness(2, 12, 0, 0);
        all.Children.Add(head);
        if (it.Watches.Count == 0) all.Children.Add(Parts.Card(Look.Text("Say “Tell me when Priya emails me”.", "Quiet")));
        foreach (var w in it.Watches) all.Children.Add(Parts.Row(w.Said, w.Why.Length > 0 ? w.Why : w.Last, Look.Side(4, Look.Icon("\uE74D", $"Delete: {w.Said}", () => it.Remove(w)), Parts.Switch(w.Said, w.On, on => it.Turn(w, on)))));
    }

    private Expander Card(Routine r)
    {
        var on = new ToggleSwitch { IsOn = r.On, OnContent = "", OffContent = "", MinWidth = 0 };
        AutomationProperties.SetName(on, r.Name);
        on.Toggled += (_, _) => { if (on.IsOn != r.On) it.Turn(r, on.IsOn); };
        var last = r.Runs.Count > 0 ? r.Runs[0] : null;
        var says = r.Running ? "Working on it" : r.Why.Length > 0 ? r.Why : $"{r.Said}. {r.Coming(DateTime.Now)}.";
        var head = Look.Spread(12, (Look.Stack(2, Look.Text(r.Name, r.Unread ? "Strong" : "Body", 1), Look.Text(says, "Small", 2), last is not null ? Look.Text(last.Line, last.How == "failed" ? "Wrong" : "Small", 2) : null), true), (on, false));
        head.Padding = new Thickness(0, 10, 0, 10);
        var run = Look.Press("Run now", () => it.Run(r));
        run.IsEnabled = !r.Running;
        var inside = Look.Stack(14, Look.Chosen(r.What), Look.Side(8, run, Look.Press("Edit", () => it.Edit(r)), Look.Press("Delete", () => App.Try(async () => { if (await App.Sure($"Delete “{r.Name}”?", "It stops running, and its results go too.", "Delete")) it.Remove(r); }))));
        foreach (var (one, i) in r.Runs.Take(8).Select((x, i) => (x, i)))
        {
            var when = Look.Text($"{(one.At.LocalDateTime.Date == DateTime.Today ? one.At.LocalDateTime.ToString("t") : one.At.LocalDateTime.ToString("ddd d MMM, t"))}{(one.Cost > 0 ? ", " + Routine.Spent(one.Cost) : "")}", "Small");
            inside.Children.Add(Look.Stack(4, Look.Spread(8, (when, true), (one.How == "done" ? Look.Press("Ask about it", () => it.TalkAbout(r, one)) : new Grid(), false)), Look.Chosen(one.Line, one.How == "failed" ? "Wrong" : "Body"), i == 0 && one.Body.Length > 0 ? new WordsView(one.Body) : null));
        }
        var card = new Expander { Header = head, Content = inside, IsExpanded = open.Contains(r.Id), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch };
        card.Expanding += (_, _) => { open.Add(r.Id); if (r.Unread) it.Saw(r); };
        card.Collapsed += (_, _) => open.Remove(r.Id);
        return card;
    }
}

internal sealed partial class RoutineEditor : UserControl
{
    private static readonly string[] Days = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"];
    private readonly TextBlock said = Look.Text("", "Wrong");

    public string Of { get; }

    public RoutineEditor(Assistant it, Routine start)
    {
        Of = start.Id;
        var now = start;
        var save = Look.Press(start.Id.Length == 0 ? "Add routine" : "Save", () => it.Save(now), true);
        var more = Look.Side(8);
        void Set(Routine next) { now = next; save.IsEnabled = now.Ready; }
        var what = new TextBox { Header = "What should Eevee do?", PlaceholderText = "Tell me what’s on my calendar and who emailed me", Text = start.What.Replace("\n", "\r"), AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 90 };
        what.TextChanged += (_, _) => Set(now with { What = what.Text.Replace('\r', '\n') });
        var name = new TextBox { Header = "Name", PlaceholderText = "Morning briefing", Text = start.Name };
        name.TextChanged += (_, _) => Set(now with { Name = name.Text });
        var kind = new ComboBox { MinWidth = 160 };
        foreach (var (id, label) in Routine.Kinds) kind.Items.Add(new ComboBoxItem { Content = label, Tag = id });
        AutomationProperties.SetName(kind, "How often");
        var time = new TimePicker { Time = new TimeSpan(start.Hour, start.Minute, 0) };
        AutomationProperties.SetName(time, "Time");
        time.TimeChanged += (_, e) => Set(now with { Hour = e.NewTime.Hours, Minute = e.NewTime.Minutes });
        ComboBox Numbers(string label, IEnumerable<int> from, Func<int, string> names, int value, Action<int> act) { var c = new ComboBox(); AutomationProperties.SetName(c, label); foreach (var n in from) c.Items.Add(new ComboBoxItem { Content = names(n), Tag = n }); c.SelectedIndex = Math.Max(0, from.ToList().IndexOf(value)); c.SelectionChanged += (_, _) => act((int)((ComboBoxItem)c.SelectedItem).Tag); return c; }
        void More()
        {
            more.Children.Clear();
            switch (now.Kind)
            {
                case "chosen":
                    for (var d = 0; d < 7; d++) { var day = d; var b = new ToggleButton { Content = Days[d][..2], IsChecked = now.Days.Contains(d), MinWidth = 44 }; AutomationProperties.SetName(b, Days[d]); b.Click += (_, _) => Set(now with { Days = b.IsChecked == true ? [.. now.Days, day] : [.. now.Days.Where(x => x != day)] }); more.Children.Add(b); }
                    break;
                case "month": more.Children.Add(Numbers("Day of the month", Enumerable.Range(1, 31), n => n == 31 ? "On the last day" : $"On day {n}", now.Date, n => Set(now with { Date = n }))); break;
                case "hours": more.Children.Add(Numbers("How far apart", [1, 2, 3, 4, 6, 8, 12], n => n == 1 ? "Every hour" : $"Every {n} hours", now.Every, n => Set(now with { Every = n }))); break;
                case "once":
                    var day1 = new CalendarDatePicker { MinDate = DateTimeOffset.Now.Date, Date = DateTime.TryParseExact(now.Once, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var on) ? on : DateTime.Today.AddDays(1) };
                    AutomationProperties.SetName(day1, "Day");
                    day1.DateChanged += (_, e) => { if (e.NewDate is { } given) Set(now with { Once = given.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) }); };
                    more.Children.Add(day1);
                    break;
            }
            more.Visibility = more.Children.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        }
        kind.SelectedIndex = Routine.Kinds.ToList().FindIndex(k => k.Id == start.Kind);
        kind.SelectionChanged += (_, _) => { Set(now with { Kind = (string)((ComboBoxItem)kind.SelectedItem).Tag }); More(); };
        More();
        var aloud = new ToggleSwitch { IsOn = start.Aloud, OnContent = "", OffContent = "", MinWidth = 0 };
        AutomationProperties.SetName(aloud, "Say it out loud");
        aloud.Toggled += (_, _) => Set(now with { Aloud = aloud.IsOn });
        said.Visibility = Visibility.Collapsed;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = Look.Boxed("Card", Look.Stack(16, what, name, Look.Stack(8, Look.Text("When"), Look.Side(8, kind, time), more), Look.Spread(12, (Look.Text("Say it out loud"), true), (aloud, false)), said, Look.Side(8, save, Look.Press("Cancel", () => it.Edit(null)))), Look.All(18));
        Set(start);
        Loaded += (_, _) => { if (start.What.Length == 0) what.Focus(FocusState.Programmatic); };
    }

    public void Problem(string? why) => (said.Text, said.Visibility) = (why ?? "", why is null ? Visibility.Collapsed : Visibility.Visible);
}
