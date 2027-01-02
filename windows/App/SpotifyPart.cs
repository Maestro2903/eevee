using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Eevee;

internal sealed partial class SpotifyPart : UserControl
{
    private readonly Assistant it;
    private readonly StackPanel all = new() { Spacing = 14 };
    private readonly TextBox client = new() { PlaceholderText = "Paste the Client ID" };
    private string drawn = "";

    public SpotifyPart(Assistant it)
    {
        this.it = it;
        AutomationProperties.SetName(client, "Spotify Client ID");
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = Look.Boxed("Card", all, new Thickness(16));
        Loaded += (_, _) => { it.Changed += Draw; drawn = ""; Draw(Part.Music); };
        Unloaded += (_, _) => it.Changed -= Draw;
    }

    private void Draw(Part what)
    {
        if (!what.HasFlag(Part.Music)) return;
        var now = $"{it.HasSpotify} {it.SpotifyOpen} {it.SpotifyProblem} {it.SpotifyId}";
        if (now == drawn) return;
        drawn = now;
        Look.Empty(all, client);
        var act = it.HasSpotify ? Look.Press("Disconnect", it.DisconnectSpotify) : it.SpotifyOpen ? Look.Press("Cancel", it.CloseSpotify) : Look.Press("Connect", it.ConnectSpotify);
        AutomationProperties.SetName(act, $"{act.Content} Spotify");
        all.Children.Add(Look.Spread(16, (Look.Stack(1, Look.Text("Spotify"), Look.Text(it.HasSpotify ? "Connected" : "Search and choose songs", "Small")), true), (act, false)));
        if (it.HasSpotify || !it.SpotifyOpen) return;
        if (client.Text.Length == 0) client.Text = it.SpotifyId;
        if (it.SpotifyProblem is { } why) all.Children.Add(Look.Text(why, "Wrong"));
        all.Children.Add(Look.Stack(8, Look.Text("1. Make an app in your Spotify account. Give it this Redirect URI:", "Quiet"), Look.Chosen(Assistant.SpotifyBack), Look.Press("Open Spotify’s page", () => App.Web("https://developer.spotify.com/dashboard"))));
        all.Children.Add(Look.Stack(8, Look.Text("2. Copy its Client ID from the app’s page.", "Quiet"), Look.Spread(8, (client, true), (Look.Press("Sign in with Spotify", () => it.ConnectSpotify(client.Text), true), false))));
    }
}
