using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Eevee;

internal sealed partial class BrowsePart : UserControl
{
    private readonly BrowsePlace? place;
    private readonly StackPanel all = new() { Spacing = 4 };
    private readonly PasswordBox key = new() { PlaceholderText = "Paste the key" };
    private readonly ComboBox runs = new() { MinWidth = Look.Control };

    public BrowsePart(Assistant it)
    {
        place = it.Browses;
        (HorizontalContentAlignment, Content) = (HorizontalAlignment.Stretch, all);
        AutomationProperties.SetName(key, "Your Browserbase key");
        AutomationProperties.SetName(runs, "Runs on");
        runs.Items.Add(new ComboBoxItem { Content = "This PC" });
        runs.Items.Add(new ComboBoxItem { Content = "Browserbase" });
        runs.SelectedIndex = place?.Cloud == true ? 1 : 0;
        runs.SelectionChanged += (_, _) => { if (place is null || place.Cloud == (runs.SelectedIndex == 1)) return; place.Cloud = runs.SelectedIndex == 1; if (place.Cloud) _ = place.Look(); };
        key.KeyDown += (_, e) => { if (e.Key == Windows.System.VirtualKey.Enter) Take(); };
        Loaded += (_, _) => { if (place is null) return; place.Changed += Draw; Draw(); if (place.Cloud) _ = place.Look(); };
        Unloaded += (_, _) => { if (place is not null) place.Changed -= Draw; };
    }

    private void Take() { if (place is not null && key.Password.Trim() is { Length: > 0 } given) App.Try(async () => { await place.Take(given); if (place.State is PlaceState.On) key.Password = ""; }); }

    private void Draw()
    {
        if (place is null) return;
        Look.Empty(all, runs, key);
        all.Children.Add(Parts.Head("Browser"));
        if (runs.SelectedIndex != (place.Cloud ? 1 : 0)) runs.SelectedIndex = place.Cloud ? 1 : 0;
        all.Children.Add(Parts.Row("Runs on", place.Cloud ? "Pages, and what’s typed into them, go through Browserbase." : "", Look.Detached(runs)));
        if (!place.Cloud) return;
        switch (place.State)
        {
            case PlaceState.On on:
                all.Children.Add(Parts.Row("Browserbase", on.Minutes is { } m ? m == 1 ? "1 minute used" : $"{m} minutes used" : "", Look.Press("Remove key", () => App.Try(place.Remove))));
                all.Children.Add(Parts.Row("Stay signed in", place.Trouble ?? "Browserbase keeps your sign-ins until you turn this off.", Parts.Switch("Stay signed in", place.Stays, to => App.Try(() => place.Stay(to)))));
                break;
            case PlaceState.Checking: all.Children.Add(Parts.Row("Browserbase", "Checking the key", new ProgressRing { Width = 18, Height = 18 })); break;
            default:
                all.Children.Add(Parts.Card(Look.Stack(12, Look.Text("Your Browserbase key"), Look.Spread(8, (Look.Detached(key), true), (Look.Press("Connect", Take, true), false)),
                    place.State is PlaceState.Problem p ? Look.Text(p.Why, "Wrong") : null, Look.Press("Get a key at Browserbase", () => App.Web("https://www.browserbase.com/settings")))));
                break;
        }
    }
}
