using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Eevee;

internal sealed partial class GooglePart : UserControl
{
    private readonly Assistant it;
    private readonly StackPanel all = new() { Spacing = 14 };
    private readonly TextBox client = new() { Header = "Client ID", PlaceholderText = "…apps.googleusercontent.com" };
    private readonly PasswordBox secret = new() { Header = "Client secret", PlaceholderText = "GOCSPX-…" };
    private bool open;
    private string drawn = "";

    public GooglePart(Assistant it)
    {
        this.it = it;
        client.TextChanged += (_, _) => { var (c, s) = GoogleAccess.Codes(client.Text); if (c is null || c == client.Text) return; client.Text = c; if (s is not null) secret.Password = s; };
        client.AcceptsReturn = false;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = Look.Boxed("Card", all, new Thickness(16));
        Loaded += (_, _) => { it.Changed += Draw; drawn = ""; Draw(Part.Google); };
        Unloaded += (_, _) => it.Changed -= Draw;
    }

    private void Draw(Part what)
    {
        if ((what & (Part.Google | Part.Phones)) == 0) return;
        var now = $"{it.Google} {it.GoogleState} {it.Phones.Ready} {open}";
        if (now == drawn) return;
        drawn = now;
        Look.Empty(all, client, secret);
        var act = it.Google is not null ? Look.Press("Disconnect", () => App.Try(async () => { if (await App.Sure("Disconnect Google?", "Eevee can’t read your mail and calendar until you connect it again.", "Disconnect")) await it.DisconnectGoogle(); })) : open ? Look.Press("Cancel", () => { it.StopSignIn(); open = false; Draw(Part.Google); }) : Look.Press("Connect", () => { open = true; Draw(Part.Google); });
        AutomationProperties.SetName(act, $"{act.Content} Google");
        var head = Look.Spread(16, (Look.Stack(1, Look.Text("Google"), Look.Text(it.Google is { Address.Length: > 0 } g ? g.Address : "Gmail and calendar", "Small")), true), (act, false));
        all.Children.Add(head);
        if (it.Google is not null) { open = false; return; }
        if (!open) return;
        if (!it.Phones.Ready) { all.Children.Add(Look.Stack(10, Look.Text("The sign-in is kept locked on your own Cloudflare, so connect that first.", "Quiet"), Look.Press("Connect Cloudflare", () => it.Introduce(SetupStep.Cloud), true))); return; }
        switch (it.GoogleState)
        {
            case GoogleState.Busy b:
                var busy = Look.Side(10, new ProgressRing { Width = 18, Height = 18 }, Look.Text(b.With, "Quiet"));
                foreach (var c in busy.Children.OfType<FrameworkElement>()) c.VerticalAlignment = VerticalAlignment.Center;
                all.Children.Add(busy);
                return;
            case GoogleState.Failed f: all.Children.Add(Look.Text(f.Why, "Wrong")); break;
        }
        all.Children.Add(Look.Stack(8, Look.Text("1. Make a client in your Google account. Choose Personal, then Desktop app.", "Quiet"), Look.Press("Open Google Cloud", () => App.Web(GoogleAccess.Making))));
        all.Children.Add(Look.Stack(8, Look.Text("2. Turn on Gmail and Calendar for it.", "Quiet"), Look.Press("Turn them on", () => App.Web(GoogleAccess.TurningOn))));
        all.Children.Add(Look.Stack(8, Look.Text("3. Paste its two codes, then sign in.", "Quiet"), Look.Detached(client), Look.Detached(secret), Look.Side(8, Look.Press("Sign in with Google", () => App.Try(() => it.ConnectGoogle(client.Text, secret.Password)), true))));
    }
}
