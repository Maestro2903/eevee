using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Eevee;

internal sealed partial class MailPage : Grid
{
    private readonly Assistant it;
    private readonly AutoSuggestBox find = new() { PlaceholderText = "Search mail", QueryIcon = Look.Glyph("search", 16), CornerRadius = new CornerRadius(17), MinHeight = 34 };
    private readonly ListView list = new() { SelectionMode = ListViewSelectionMode.Single };
    private readonly ContentControl side = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch }, state = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch };
    private readonly Button write;
    private readonly Grid left;
    private (Letters Mail, Letter? Opened, bool Opening, string? Problem) drawn;
    private DraftView? draft;
    private bool filling;
    private FrameworkElement? backs;
    private IReadOnlyList<Letter> shown = [];

    public MailPage(Assistant it)
    {
        this.it = it;
        AutomationProperties.SetName(find, "Search mail");
        AutomationProperties.SetName(list, "Emails");
        write = Look.Press("New email", () => it.Write(Draft.Empty), true);
        find.QuerySubmitted += (_, _) => it.LoadMail(find.Text);
        list.SelectionChanged += (_, _) => { if (!filling && list.SelectedItem is FrameworkElement { Tag: Letter l }) { if (l.Id == it.Opened?.Id) return; it.Write(null); it.Read(l); } };
        var top = Look.Spread(8, (find, true), (write, false));
        top.Padding = new Thickness(16, 16, 16, 10);
        left = new Grid { RowDefinitions = { new RowDefinition { Height = GridLength.Auto }, new RowDefinition { Height = GridLength.Auto }, new RowDefinition() } };
        SetRow(state, 1);
        SetRow(list, 2);
        foreach (var c in new UIElement[] { top, state, list }) left.Children.Add(c);
        ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(360) });
        ColumnDefinitions.Add(new ColumnDefinition());
        SetColumn(side, 1);
        Children.Add(left);
        Children.Add(side);
        Loaded += (_, _) => { it.Changed += Draw; if (it.HasMail && it.Mail == Letters.None) it.LoadMail(""); drawn = default; Draw(Part.Mail); };
        Unloaded += (_, _) => it.Changed -= Draw;
        SizeChanged += (_, _) => Lay();
    }

    private FrameworkElement Back()
    {
        var b = Look.Icon("chevron_left", "Back to the list", () => { it.Write(null); list.SelectedItem = null; it.Shut(); Lay(); });
        b.Margin = new Thickness(-8, 0, 0, 0);
        b.Visibility = ActualWidth < 760 ? Visibility.Visible : Visibility.Collapsed;
        return backs = b;
    }

    private void Lay()
    {
        if (backs is not null) backs.Visibility = ActualWidth < 760 ? Visibility.Visible : Visibility.Collapsed;
        var (narrow, reads) = (ActualWidth < 760, it.Opened is not null || it.Writes is not null);
        (ColumnDefinitions[0].Width, ColumnDefinitions[1].Width) = narrow ? reads ? (new GridLength(0), new GridLength(1, GridUnitType.Star)) : (new GridLength(1, GridUnitType.Star), new GridLength(0)) : (new GridLength(360), new GridLength(1, GridUnitType.Star));
    }

    private void Draw(Part what)
    {
        if (!what.HasFlag(Part.Mail)) return;
        if (!it.HasMail)
        {
            left.Visibility = Visibility.Collapsed;
            SetColumn(side, 0);
            SetColumnSpan(side, 2);
            if (side.Content is not ScrollViewer { Tag: "connect" }) side.Content = Connecting();
            (ColumnDefinitions[0].Width, ColumnDefinitions[1].Width) = (new GridLength(1, GridUnitType.Star), new GridLength(0));
            return;
        }
        left.Visibility = Visibility.Visible;
        SetColumn(side, 1);
        SetColumnSpan(side, 1);
        if (!ReferenceEquals(drawn.Mail, it.Mail)) Fill();
        if (it.Writes is { } d) { if (draft is null || !ReferenceEquals(side.Content, draft)) side.Content = draft = new DraftView(it, d, Back()); else draft.Show(d); }
        else if (draft is not null || drawn.Opened != it.Opened || drawn.Opening != it.Opening || drawn.Problem != it.OpenProblem || side.Content is ScrollViewer { Tag: "connect" }) { draft = null; side.Content = it.Opened is { } l ? Letter(l) : null; }
        drawn = (it.Mail, it.Opened, it.Opening, it.OpenProblem);
        Lay();
    }

    private ScrollViewer Connecting()
    {
        var s = Look.Scroll(new MailConnect(it) { MaxWidth = 512, Margin = new Thickness(24), VerticalAlignment = VerticalAlignment.Center });
        s.Tag = "connect";
        return s;
    }

    private void Fill()
    {
        filling = true;
        var (old, now) = (shown, it.Mail.Items);
        shown = now;
        var same = old.Select(l => l.Id).SequenceEqual(now.Select(l => l.Id)) && list.Items.Count == now.Count;
        if (!same) list.Items.Clear();
        for (var i = 0; i < now.Count; i++)
        {
            var l = now[i];
            if (same && ReferenceEquals(l, old[i])) continue;
            var from = Look.Text(l.From.Length > 0 ? l.From : l.Address, l.Unread ? "Strong" : "Body", 1);
            var row = Look.Stack(2, Look.Spread(8, (from, true), (Look.Text(l.When(DateTimeOffset.Now), "Small"), false)), Look.Text(l.Subject.Length > 0 ? l.Subject : "No subject", "Quiet", 1));
            (row.Tag, row.Padding) = (l, new Thickness(0, 9, 0, 9));
            AutomationProperties.SetName(row, $"{(l.Unread ? "Unread. " : "")}{l.From}. {l.Subject}");
            if (same && list.Items[i] is ListViewItem had) (had.Content, had.Tag) = (row, l); else list.Items.Add(new ListViewItem { Content = row, Tag = l, HorizontalContentAlignment = HorizontalAlignment.Stretch });
            if (!same && l.Id == it.Opened?.Id) list.SelectedIndex = i;
        }
        var says = it.Mail.Problem is { } p ? Look.Text(p, "Wrong") : !it.Mail.Loading && it.Mail.Items.Count == 0 ? Look.Text(it.Mail.Query.Length > 0 ? "No email matches that." : "No email here.", "Quiet") : null;
        if (says is not null) says.Margin = new Thickness(16, 4, 16, 8);
        state.Content = it.Mail.Loading ? new ProgressBar { IsIndeterminate = true, Margin = new Thickness(16, 0, 16, 0) } : says;
        filling = false;
    }

    private ScrollViewer Letter(Letter l)
    {
        var head = Look.Spread(0, (Back(), false), (Look.Chosen(l.Subject.Length > 0 ? l.Subject : "No subject", "Title"), true));
        var who = Look.Chosen($"{l.From}{(l.Address.Length > 0 && l.Address != l.From ? $", {l.Address}" : "")}", "Quiet");
        var date = l.Date is { } at ? Look.Text(at.LocalDateTime.ToString("f"), "Small") : null;
        var files = l.Attachments.Count > 0 ? Look.Text("Attached: " + string.Join(", ", l.Attachments), "Small") : null;
        UIElement body = it.OpenProblem is { } why ? Look.Text(why, "Wrong") : it.Opening ? new ProgressRing { Width = 24, Height = 24, HorizontalAlignment = HorizontalAlignment.Left } : Look.Chosen(l.Text);
        var all = Look.Sheet(16, head, Look.Stack(2, who, date, files), Look.Side(8, Look.Press("Reply", () => it.Write(Draft.Answer(l))), Look.Press("Ask Eevee to reply", () => { it.Go(new Place.Chat()); it.Type($"Draft a reply to the email from {l.From} about “{l.Subject}”."); })), body);
        return Look.Scroll(all);
    }
}

internal sealed partial class MailConnect : UserControl
{
    public MailConnect(Assistant it)
    {
        var address = new TextBox { PlaceholderText = "you@gmail.com", Header = "Gmail address" };
        var password = new PasswordBox { PlaceholderText = "16 letters", Header = "App password" };
        var said = Look.Text("", "Wrong");
        var busy = new ProgressRing { Width = 18, Height = 18, Visibility = Visibility.Collapsed };
        var connect = Look.Press("Connect", () => { it.ConnectMail(address.Text, password.Password); password.Password = ""; }, true);
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = Look.Stack(14, Look.Text("Read and answer your email", "Title"), Look.Text("Google gives each app its own password. It needs 2-Step Verification. Eevee keeps it locked on this PC.", "Quiet"),
            Look.Press("Make an app password", () => App.Web("https://myaccount.google.com/apppasswords")), address, password, Look.Side(10, connect, busy), said);
        void Draw(Part what) { if (!what.HasFlag(Part.Mail)) return; (said.Text, said.Visibility) = (it.MailProblem ?? "", it.MailProblem is null ? Visibility.Collapsed : Visibility.Visible); connect.IsEnabled = !it.MailBusy; busy.Visibility = it.MailBusy ? Visibility.Visible : Visibility.Collapsed; }
        Loaded += (_, _) => { it.Changed += Draw; Draw(Part.Mail); };
        Unloaded += (_, _) => it.Changed -= Draw;
    }
}

internal sealed partial class DraftView : UserControl
{
    private readonly Assistant it;
    private readonly TextBox to, cc, bcc, subject, body;
    private readonly ContentControl files = new();
    private readonly TextBlock said = Look.Text("", "Wrong");
    private readonly Button send;
    private Draft now;

    public DraftView(Assistant it, Draft start, FrameworkElement back)
    {
        (this.it, now) = (it, start);
        TextBox Line(string name, string text) => new() { Header = name, Text = text };
        (to, cc, bcc, subject) = (Line("To", start.To), Line("Cc", start.Cc), Line("Bcc", start.Bcc), Line("Subject", start.Subject));
        body = new TextBox { Header = "Message", AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 220, Text = start.Body.Replace("\n", "\r") };
        send = Look.Press("Send", () => it.SendMail(Typed()), true);
        foreach (var b in new[] { to, cc, bcc, subject, body }) b.TextChanged += (_, _) => send.IsEnabled = Typed().Ready;
        var head = Look.Spread(0, (back, false), (Look.Text(start.Answers is null ? "New email" : "Reply", "Title"), true));
        var all = Look.Sheet(12, head, to, cc, bcc, subject, body, files, said, Look.Side(8, send, Look.Press("Attach", () => App.Try(Attach)), Look.Press("Discard", () => it.Write(null))));
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = Look.Scroll(all);
        Show(start);
        Loaded += (_, _) => (start.Answers is null ? to : body).Focus(FocusState.Programmatic);
    }

    private Draft Typed() => now with { To = to.Text.Trim(), Cc = cc.Text.Trim(), Bcc = bcc.Text.Trim(), Subject = subject.Text, Body = body.Text.Replace("\r\n", "\n").Replace('\r', '\n') };

    private async Task Attach()
    {
        var ask = new Microsoft.Windows.Storage.Pickers.FileOpenPicker(XamlRoot.ContentIslandEnvironment.AppWindowId);
        ask.FileTypeFilter.Add("*");
        it.Write(Typed() with { Files = [.. now.Files, .. (await ask.PickMultipleFilesAsync()).Select(f => f.Path).Where(f => !now.Files.Contains(f))] });
    }

    public void Show(Draft d)
    {
        now = d;
        files.Content = d.Files.Count > 0 ? ChatPage.Given(d.Files, path => it.Write(Typed() with { Files = [.. now.Files.Where(f => f != path)] })) : null;
        (said.Text, said.Visibility) = (d.Problem ?? "", d.Problem is null ? Visibility.Collapsed : Visibility.Visible);
        (send.Content, send.IsEnabled) = (d.Sending ? "Sending" : "Send", Typed().Ready);
    }
}
