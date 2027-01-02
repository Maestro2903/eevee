using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using QRCoder;
using Windows.Foundation;
using Windows.Security.Credentials.UI;

namespace Eevee;

internal static class Hello
{
    public static async Task<bool> Asks(string why)
    {
        try
        {
            var can = await UserConsentVerifier.CheckAvailabilityAsync();
            if (can is UserConsentVerifierAvailability.NotConfiguredForUser or UserConsentVerifierAvailability.DeviceNotPresent) return await App.Sure(why + "?", "Windows Hello isn’t set up on this PC, so Eevee can’t check that it’s you.", "Allow");
            if (can != UserConsentVerifierAvailability.Available) { App.Say(can == UserConsentVerifierAvailability.DisabledByPolicy ? "Windows Hello is turned off by your organisation, so this can’t be allowed here." : "Windows Hello is busy. Try again in a moment."); return false; }
            return await UserConsentVerifierInterop.RequestVerificationForWindowAsync(App.Handle, why + ".") == UserConsentVerificationResult.Verified;
        }
        catch (COMException) { return false; }
    }
}

internal sealed partial class PhonePart : UserControl
{
    private readonly Assistant it;
    private readonly StackPanel all = new() { Spacing = 4 };
    private readonly PasswordBox token = new() { PlaceholderText = "Paste the token" };
    private string drawn = "";
    private bool adding;

    public PhonePart(Assistant it)
    {
        this.it = it;
        AutomationProperties.SetName(token, "Cloudflare token");
        token.KeyDown += (_, e) => { if (e.Key == Windows.System.VirtualKey.Enter) Take(); };
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = all;
        Loaded += (_, _) => { it.Changed += Draw; it.AskPhones(); Draw(Part.Phones); };
        Unloaded += (_, _) => { it.Changed -= Draw; it.DropCode(); };
    }

    private void Take() { var given = token.Password; token.Password = ""; adding = false; it.TakeToken(given); }

    private static Border Card(UIElement inside) => Look.Boxed("Card", inside, new Thickness(16));
    private static Grid Row(string title, string about, FrameworkElement control) { var row = Look.Spread(16, (about.Length == 0 ? Look.Text(title) : Look.Stack(1, Look.Text(title), Look.Text(about, "Small")), true), (control, false)); row.MinHeight = 32; return row; }

    private ToggleSwitch Right(Phone phone, string what, string name)
    {
        var s = new ToggleSwitch { IsOn = phone.Has(what), OnContent = "", OffContent = "", MinWidth = 0, Margin = new Thickness(0, 0, -12, 0) };
        AutomationProperties.SetName(s, $"{name}, {phone.Name}");
        s.Toggled += (_, _) => { if (s.IsOn != phone.Has(what)) { drawn = ""; App.Try(() => it.Give(phone, what, s.IsOn)); } };
        return s;
    }

    private void Draw(Part what)
    {
        if ((what & (Part.Phones | Part.Tools | Part.Music | Part.Google)) == 0) return;
        var now = $"{it.Phones} {string.Join("|", it.Phones.Items)} {string.Join("|", it.Phones.Leaving)} {it.PhoneCode} {it.Relay} {it.KeepsToken} {it.HasToken} {it.AgentsBusy} {it.AgentsProblem} {adding} {it.Google is null} {string.Join(",", it.Lent)} {it.RelayIsOld}";
        if (now == drawn) return;
        drawn = now;
        Look.Empty(all, token);
        foreach (var phone in it.Phones.Items)
        {
            var (p, risks) = (phone, new List<string>());
            if (p.Keys || p.Logins) risks.Add("If you lose the phone, make new keys.");
            if (p.Shell) risks.Add("Terminal commands run without asking here.");
            all.Children.Add(Card(Look.Stack(10,
                Row(p.Name, p.On ? "Connected now" : "Not connected", Look.Press("Remove", () => App.Try(async () => { if (await App.Sure($"Remove {p.Name}?", "It can’t reach Eevee any more until you add it again.", "Remove")) it.RemovePhone(p); }))),
                Row("Works without this PC", p.Keys ? "Has a copy of your AI and voice keys" : "", Right(p, "keys", "Works without this PC")),
                Row("Chats", "Also while this PC is off, locked on your Cloudflare", Right(p, "chats", "Chats")),
                it.Google is null && !p.Google ? null : Row("Google", "Your Gmail and calendar, also while this PC is off", Right(p, "google", "Google")),
                it.Lent.Count == 0 && !p.Logins ? null : Row("Accounts", string.Join(", ", it.Lent.Append("routines")) + ". Also while this PC is off", Right(p, "logins", "Accounts")),
                Row("Files", "To look at, not to change", Right(p, "files", "Files")),
                Row("Terminal", p.Open ? "Open now" : "", Right(p, "shell", "Terminal")),
                risks.Count > 0 ? Look.Text(string.Join(" ", risks), "Small") : null)));
        }
        foreach (var why in it.Phones.Leaving) all.Children.Add(Look.Text(why, "Wrong"));
        if (it.PhoneCode.Length > 0) all.Children.Add(Card(Code(it.PhoneCode, it.DropCode)));
        else if (it.Phones.Ready)
        {
            all.Children.Add(Card(Row(it.Phones.Items.Count == 0 ? "Talk to Eevee from anywhere" : "Add another phone", it.Phones.Problem.Length > 0 ? it.Phones.Problem : it.Phones.Items.Count == 0 ? "Open Eevee on your phone, then scan the code." : "", Look.Press("Add phone", () => App.Try(it.AddPhone), it.Phones.Items.Count == 0))));
            all.Children.Add(Card(Agents()));
            if (it.Phones.Items.Count > 0) all.Children.Add(Card(Row("Keep this PC awake", "So your phone can reach it. The screen still turns off. With the lid closed, Windows decides.", App.Stay())));
        }
        if (!it.Phones.Ready || adding || it.Relay is not (RelayState.Idle or RelayState.Ready)) all.Children.Add(Card(Relay()));
        else if (it.RelayIsOld && it.HasToken) all.Children.Add(Card(Row("Your relay needs an update", "", Look.Press("Update", () => App.Try(() => it.Renew()), true))));
        if (it.Phones.Ready && !adding && it.Relay is RelayState.Idle or RelayState.Ready && it.Phones.Ready && !adding) all.Children.Add(Card(Row("Cloudflare token", it.KeepsToken ? "Saved, locked on this PC" : "Add it once, and Eevee won’t ask again", it.KeepsToken ? Look.Press("Forget", it.ForgetToken) : Look.Press("Add", () => { adding = true; Draw(Part.Phones); }))));
    }

    private StackPanel Relay()
    {
        switch (it.Relay)
        {
            case RelayState.Setting s:
                var busy = Look.Side(10, new ProgressRing { Width = 18, Height = 18 }, Look.Text(s.Step switch { RelayStep.Account => "Finding your account", RelayStep.Upload => "Putting the relay there", _ => "Waiting for it to answer" }, "Quiet"));
                foreach (var c in busy.Children.OfType<FrameworkElement>()) c.VerticalAlignment = VerticalAlignment.Center;
                return Look.Stack(0, busy);
            case RelayState.Taken taken:
                return Look.Stack(12, Look.Text("Another PC already uses Eevee on this Cloudflare account. If you go on, that one is cut off, with its phones.", "Quiet"), Look.Side(8, Look.Press("Use it here instead", () => it.TakeOver(taken.On)), Look.Press("Cancel", it.ForgetToken)));
            case RelayState.Choosing c:
                return Look.Stack(10, [Look.Text("Which account is it on?", "Quiet"), .. c.Accounts.Select(a => Look.Press(a.Name, () => it.Choose(a)))]);
            default:
                var why = it.Relay is RelayState.Failed f ? Look.Text(f.Why, "Wrong") : null;
                return Look.Stack(12,
                    it.Phones.Ready ? null : Look.Stack(1, Look.Text("Use Eevee from your phone", "Strong"), Look.Text("Your phone and this PC meet on your own Cloudflare account. It’s free, and Cloudflare can’t read what passes.", "Quiet")),
                    why, Look.Text(Service.Cloudflare.Steps, "Quiet"), Look.Side(8, Look.Press("Get a token", () => App.Web(Service.Cloudflare.Page)), it.HasToken ? Look.Press("Try again", () => App.Try(() => it.Renew(true))) : null),
                    Look.Spread(8, (Look.Detached(token), true), (Look.Press("Connect", Take, true), false)));
        }
    }

    private FrameworkElement Agents()
    {
        var on = it.Phones.Agents;
        var minds = it.AgentMinds;
        if (it.AgentsBusy) return Row("Research in the cloud", "", new ProgressRing { Width = 18, Height = 18 });
        var who = minds.Contains(it.Ring.Mind) ? it.Ring.Mind : minds.Count > 0 ? minds[0] : null;
        var about = on ? $"Your {it.Phones.Mind.Name} key is on your Cloudflare account" : who is null ? "Needs an AI that can search the web" : $"Works while this PC sleeps. It puts your {who.Name} key on your Cloudflare account";
        var press = Look.Press(on ? "Turn off" : "Turn on", () => App.Try(() => it.CloudAgents(on ? null : who)));
        press.IsEnabled = it.HasToken && (on || who is not null);
        var row = Row("Research in the cloud", about, press);
        return it.AgentsProblem is { } why ? Look.Stack(8, row, Look.Text(why, "Wrong")) : row;
    }

    public static Border Square(string code, double size, string name)
    {
        using var made = QRCodeGenerator.GenerateQrCode(code, QRCodeGenerator.ECCLevel.M);
        var dots = new GeometryGroup { FillRule = FillRule.Nonzero };
        var rows = made.ModuleMatrix;
        for (var y = 0; y < rows.Count; y++)
            for (var x = 0; x < rows.Count; x++)
            {
                if (!rows[y][x]) continue;
                var from = x;
                while (x + 1 < rows.Count && rows[y][x + 1]) x++;
                dots.Children.Add(new RectangleGeometry { Rect = new Rect(from, y, x - from + 1, 1.02) });
            }
        var picture = new Microsoft.UI.Xaml.Shapes.Path { Data = dots, Fill = new SolidColorBrush(Look.Of(0xFF000000)), Width = rows.Count, Height = rows.Count };
        var sheet = new Border { Background = new SolidColorBrush(Look.Of(0xFFFFFFFF)), CornerRadius = new CornerRadius(8), Child = new Viewbox { Width = size, Height = size, Child = picture } };
        AutomationProperties.SetName(sheet, name);
        return sheet;
    }

    public static StackPanel Code(string code, Action cancel)
    {
        var sheet = Square(code, 240, "Code for your phone");
        sheet.HorizontalAlignment = HorizontalAlignment.Center;
        var stop = Look.Press("Cancel", cancel);
        stop.HorizontalAlignment = HorizontalAlignment.Center;
        var say = Look.Text("Open Eevee on your phone, then scan the code.", "Quiet");
        say.HorizontalAlignment = HorizontalAlignment.Center;
        return Look.Stack(14, sheet, say, stop);
    }
}
