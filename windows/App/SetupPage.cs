using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;

namespace Eevee;

internal sealed partial class SetupPage : UserControl
{
    private const double Wide = 520;
    private static readonly (string Name, string Title, string About)[] Words =
    [
        ("Cloudflare", "Keep your keys on your Cloudflare", "Every key and sign-in is locked on this PC first, so Cloudflare can’t read them. A free account is enough."),
        ("AI", "Choose your AI", "It’s what Eevee thinks with. You pay the company directly."),
        ("Voice", "Choose a voice", "It hears you, and speaks for Eevee."),
        ("Accounts", "Connect what you use", "You can also do this later, in Settings."),
    ];
    private readonly Assistant it;
    private readonly Grid top = new() { MaxWidth = Wide, ColumnSpacing = 10 }, foot = new() { MaxWidth = Wide, ColumnSpacing = 10 };
    private readonly StackPanel body = new() { Spacing = 20, MaxWidth = Wide + 56, Padding = new Thickness(28, 36, 28, 32) };
    private readonly Flower flower = new(64) { HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(-3, 0, 0, -4) };
    private readonly PasswordBox token = new() { PlaceholderText = "Paste the token" };
    private readonly Dictionary<Service, KeyBox> boxes = [];
    private readonly GooglePart google;
    private readonly ScrollViewer scroll;
    private Service mind, speech;
    private SetupStep shown = (SetupStep)(-1);
    private string drawn = "";
    private bool names = true;

    public SetupPage(Assistant it)
    {
        this.it = it;
        (mind, speech) = (it.Ring.Mind, it.Ring.Speech);
        google = new GooglePart(it);
        AutomationProperties.SetName(token, "Cloudflare token");
        token.KeyDown += (_, e) => { if (e.Key == Windows.System.VirtualKey.Enter) { e.Handled = true; Connect(); } };
        scroll = Look.Scroll(body);
        var all = new Grid();
        foreach (var tall in new[] { GridLength.Auto, new GridLength(1, GridUnitType.Star), GridLength.Auto }) all.RowDefinitions.Add(new RowDefinition { Height = tall });
        var (head, tail) = (new Border { Padding = new Thickness(28, 52, 28, 0), Child = top }, new Border { Padding = new Thickness(28, 16, 28, 16), Child = foot });
        var edge = Look.Boxed("Line", new Grid());
        edge.VerticalAlignment = VerticalAlignment.Top;
        foreach (var (e, n) in new FrameworkElement[] { head, scroll, tail, edge }.Zip([0, 1, 2, 2])) { Grid.SetRow(e, n); all.Children.Add(e); }
        Content = Look.Boxed("Page", all);
        SizeChanged += (_, e) => { var wide = e.NewSize.Width >= 540; if (wide != names) { names = wide; Steps(); } };
        Loaded += (_, _) => { it.Changed -= Draw; it.Changed += Draw; it.AskPhones(); drawn = ""; Draw(Part.Setup); };
        Unloaded += (_, _) => { it.Changed -= Draw; it.DropCode(); };
    }

    private SetupStep At => it.Step;
    private bool Works(Service s) => it.Ring.Works(s);
    private bool Can(SetupStep s) => s == SetupStep.Cloud || (it.PastCloud || it.Ring.Enough) && (s == SetupStep.Mind || Works(it.Ring.Mind) && (s == SetupStep.Voice || Works(it.Ring.Speech)));
    private bool Done(SetupStep s) => s switch { SetupStep.Cloud => it.OnCloudflare, SetupStep.Mind => Works(it.Ring.Mind), SetupStep.Voice => it.Ring.Enough && At == SetupStep.More, _ => false };
    private void Connect() { var given = token.Password; token.Password = ""; if (given.Trim().Length > 0) it.TakeToken(given); }

    public void Again() { drawn = ""; Draw(Part.Setup); }

    private void Draw(Part what)
    {
        if ((what & (Part.Setup | Part.Model | Part.Phones | Part.Google | Part.Music | Part.Tools)) == 0) return;
        if (At == SetupStep.Mind && Works(mind) && it.Ring.Mind != mind) it.Ring.Use(mind);
        if (At == SetupStep.Voice && Works(speech) && it.Ring.Speech != speech) it.Ring.Use(speech);
        var now = $"{At} {mind.Id} {speech.Id} {string.Concat(Service.All.Select(s => it.Ring.Works(s) ? 1 : 0))} {it.Vault?.State} {it.Vault?.Why} {it.Vault?.On} {it.Vault?.HasRelay} {it.Relay} {it.HasToken} {it.Phones.Ready} {it.Phones.Problem} {string.Join("|", it.Phones.Items)} {it.PhoneCode} {it.Setup} {it.Why} {it.HasSpotify} {string.Join("|", it.Plugs.Select(p => p.Id + it.StateOf(p)?.State))}";
        if (now == drawn) return;
        drawn = now;
        Steps();
        Look.Empty(body, [flower, token, google, .. boxes.Values]);
        if (At == SetupStep.Cloud) body.Children.Add(Look.Detached(flower));
        var title = Look.Text(Words[(int)At].Title, "Title");
        AutomationProperties.SetHeadingLevel(title, Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level1);
        body.Children.Add(Look.Stack(6, title, Look.Text(Words[(int)At].About, "Quiet")));
        foreach (var e in At switch { SetupStep.Cloud => [Cloud()], SetupStep.Mind => Picks(Service.Minds, mind, s => mind = s), SetupStep.Voice => Picks(Service.Speakers, speech, s => speech = s), _ => More() }) body.Children.Add(e);
        Foot();
        if (shown == At) return;
        shown = At;
        scroll.ChangeView(null, 0, null, true);
    }

    private void Steps()
    {
        top.Children.Clear();
        top.ColumnDefinitions.Clear();
        void Put(FrameworkElement e, bool wide) { top.ColumnDefinitions.Add(new ColumnDefinition { Width = wide ? new GridLength(1, GridUnitType.Star) : GridLength.Auto }); Grid.SetColumn(e, top.ColumnDefinitions.Count - 1); e.VerticalAlignment = VerticalAlignment.Center; top.Children.Add(e); }
        foreach (var s in Enum.GetValues<SetupStep>())
        {
            var (here, n) = (s == At, (int)s);
            if (n > 0) Put(Look.Boxed("Line", new Grid()), true);
            FrameworkElement mark = Done(s) && !here ? Look.Glyph("checkmark", 13) : Look.Text($"{n + 1}", here ? "MarkTextHere" : "MarkText");
            (mark.HorizontalAlignment, mark.VerticalAlignment) = (HorizontalAlignment.Center, VerticalAlignment.Center);
            var round = Look.Boxed(here ? "MarkHere" : "Mark", mark);
            var name = Look.Text(Words[n].Name, here ? "Strong" : "Quiet", 1);
            (name.FontSize, name.VerticalAlignment) = (13, VerticalAlignment.Center);
            var press = new Button { Style = Look.Style("Bare"), Content = Look.Side(8, round, names || here ? name : null), IsEnabled = Can(s) || here, Opacity = Can(s) || here ? 1 : 0.6, IsHitTestVisible = !here };
            press.Click += (_, _) => it.Step = s;
            AutomationProperties.SetName(press, $"{Words[n].Name}, step {n + 1} of {Words.Length}");
            Put(press, false);
        }
    }

    private void Foot()
    {
        foot.Children.Clear();
        foot.ColumnDefinitions.Clear();
        void Put(FrameworkElement e, bool wide = false) { foot.ColumnDefinitions.Add(new ColumnDefinition { Width = wide ? new GridLength(1, GridUnitType.Star) : GridLength.Auto }); Grid.SetColumn(e, foot.ColumnDefinitions.Count - 1); e.VerticalAlignment = VerticalAlignment.Center; foot.Children.Add(e); }
        void Go(string name, bool can, Action act) { var b = Look.Press(name, act, true); b.IsEnabled = can; Put(b); }
        void Next() => it.Step = At + 1;
        if (At != SetupStep.Cloud) Put(Look.Press("Back", () => it.Step = At - 1));
        Put(it is { Setup: Setup.Failed } && At == SetupStep.More ? Look.Text(it.Why, "Wrong", 3) : new Grid(), true);
        switch (At)
        {
            case SetupStep.Cloud:
                var busy = it.Relay is RelayState.Setting || it.Vault?.State == VaultState.Busy;
                if (!it.OnCloudflare && it.Ring.Enough && !busy) Put(Look.Press("Not now", it.EndSetup));
                Go("Continue", it.PastCloud, Next);
                break;
            case SetupStep.Mind: Go("Continue", Works(mind), Next); break;
            case SetupStep.Voice:
                if (!Works(speech) && Works(Service.ThisPC)) Put(Look.Press("Use this PC’s voice", () => { speech = Service.ThisPC; it.Ring.Use(speech); Next(); }));
                Go("Continue", Works(speech), Next);
                break;
            default:
                if (it.Setup == Setup.Failed) Put(Look.Press("Try again", () => _ = it.Retry()));
                if (it.Setup == Setup.Starting) Put(new ProgressRing { Width = 18, Height = 18 });
                Go("Start using Eevee", it.Setup == Setup.Ready, it.EndSetup);
                break;
        }
    }

    private static StackPanel Busy(string what)
    {
        var all = Look.Side(10, new ProgressRing { Width = 18, Height = 18 }, Look.Text(what, "Quiet"));
        foreach (var c in all.Children.OfType<FrameworkElement>()) c.VerticalAlignment = VerticalAlignment.Center;
        return all;
    }

    private Border Cloud()
    {
        var vault = it.Vault;
        var on = it.OnCloudflare;
        FrameworkElement inside = on ? Look.Text("Your keys go there from now on. What opens them stays on this PC.", "Quiet")
            : it.Relay is RelayState.Setting or RelayState.Choosing or RelayState.Taken ? Relay()
            : vault?.State == VaultState.Busy ? Busy("Trying the lock")
            : vault?.State == VaultState.Others ? Look.Stack(12, Look.Text(vault.Why, "Wrong"), Look.Press("Replace them", () => App.Try(() => vault.TurnOn(true))))
            : vault?.State == VaultState.Failed ? Look.Stack(12, Look.Text(vault.Why, "Wrong"), Look.Press("Try again", () => App.Try(() => vault.TurnOn())), Relay())
            : vault is { HasRelay: true } && it.Relay is RelayState.Ready or RelayState.Idle && vault?.HasRelay == true && vault.State != VaultState.Old ? Look.Press("Keep keys there", () => App.Try(() => vault.TurnOn()), true)
            : Relay();
        return Parts.Card(Look.Stack(14, Look.Spread(14, (Look.Logo(Service.Cloudflare), false), (Look.Text("Cloudflare", "Medium"), true), (Look.Text(on ? "Connected" : "", "Quiet"), false)), inside));
    }

    private FrameworkElement Relay()
    {
        switch (it.Relay)
        {
            case RelayState.Setting s: return Busy(s.Step switch { RelayStep.Account => "Finding your account", RelayStep.Upload => "Putting Eevee’s part there", _ => "Waiting for it to answer" });
            case RelayState.Taken taken: return Look.Stack(12, Look.Text("Another PC already uses Eevee on this Cloudflare account. Using it here stops that PC’s phones, and the keys it keeps there.", "Wrong"), Look.Side(8, Look.Press("Use it here", () => it.TakeOver(taken.On)), Look.Press("Use another account", it.ForgetToken)));
            case RelayState.Choosing c: return Look.Stack(10, [Look.Text("This token can see more than one account. Which one should Eevee use?"), .. c.Accounts.Select(a => Look.Press(a.Name, () => it.Choose(a)))]);
            default:
                var why = it.Relay is RelayState.Failed f ? Look.Text(f.Why, "Wrong") : null;
                return Look.Stack(12, why, Look.Text(Service.Cloudflare.Steps, "Quiet"), Look.Spread(8, (Look.Detached(token), true), (Look.Press("Connect", Connect, true), false)),
                    Look.Side(8, Look.Press("Create a token", () => App.Web(Service.Cloudflare.Page)), it.HasToken ? Look.Press("Connect again", () => App.Try(() => it.Renew(true))) : null),
                    Look.Text("You’re only asked once. It stays locked on this PC, and can change what runs on your Cloudflare.", "Small"));
        }
    }

    private IEnumerable<FrameworkElement> Picks(IReadOnlyList<Service> all, Service chosen, Action<Service> choose)
    {
        var list = new StackPanel { Spacing = 8 };
        foreach (var s in all)
        {
            var (here, mine) = (s == chosen, s == Service.ThisPC);
            FrameworkElement logo = mine ? Look.Glyph("desktop", 20) : Look.Logo(s);
            if (here)
            {
                var head = Look.Spread(14, (logo, false), (Look.Stack(2, Look.Text(s.Name, "Medium"), Look.Text(s.About, "Small")), true));
                if (!boxes.TryGetValue(s, out var box) && !mine) boxes[s] = box = new KeyBox(it.Ring, s, s == Service.OpenRouter ? it.SignInToOpenRouter : s == Service.ChatGPT ? it.SignInToChatGPT : null);
                list.Children.Add(Look.Boxed("Picked", mine ? head : Look.Stack(14, head, Look.Detached(box!)), new Thickness(16)));
                continue;
            }
            var row = Look.Spread(14, (logo, false), (Look.Text(s.Name, "Medium"), true), (Look.Text(mine ? "Free, no key" : Works(s) ? "Connected" : "", "Quiet"), false));
            row.Padding = new Thickness(16, 0, 16, 0);
            row.MinHeight = 48;
            var press = new Button { Style = Look.Style("Bare"), Content = row, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch };
            press.Click += (_, _) => { choose(s); Again(); };
            AutomationProperties.SetName(press, s.Name);
            list.Children.Add(Look.Boxed("Card", press));
        }
        yield return list;
    }

    private IEnumerable<FrameworkElement> More()
    {
        var phone = it.Phones.Items.LastOrDefault();
        yield return it.PhoneCode.Length > 0 ? Parts.Card(PhonePart.Code(it.PhoneCode, it.DropCode))
            : Parts.Row(phone?.Name ?? "Your phone", phone is not null ? "" : it.Phones.Problem.Length > 0 ? it.Phones.Problem : "Open Eevee on it, then scan the code.",
                phone is not null ? Look.Text("Added", "Quiet") : it.Phones.Ready ? Look.Press("Show the code", () => App.Try(it.AddPhone), true) : it.OnCloudflare ? new ProgressRing { Width = 18, Height = 18 } : new Grid());
        yield return Look.Detached(google);
        var list = new StackPanel { Spacing = 4 };
        list.Children.Add(Parts.Row("Spotify", "", it.HasSpotify ? Look.Text("Connected", "Quiet") : Parts.Named(Look.Press("Connect", it.ConnectSpotify), "Connect Spotify")));
        foreach (var (name, url) in Plug.Known)
        {
            var mine = it.Plugs.FirstOrDefault(p => p.Name == name);
            var state = mine is null ? "" : it.StateOf(mine)?.State ?? "";
            list.Children.Add(Parts.Row(name, mine is null || state == "on" ? "" : it.Says(mine), mine is null ? Parts.Named(Look.Press("Connect", () => it.AddPlugs([Plug.At(name, url)])), "Connect " + name)
                : state == "on" ? Look.Text("Connected", "Quiet") : state is "sign_in" or "failed" ? Look.Press("Sign in", () => it.SignIn(mine)) : new ProgressRing { Width = 18, Height = 18 }));
        }
        Parts.Gather(list);
        yield return list;
    }
}
