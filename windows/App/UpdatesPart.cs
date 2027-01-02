using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Eevee;

internal sealed partial class UpdatesPart : UserControl
{
    private readonly StackPanel all = new() { Spacing = 4 };

    public UpdatesPart()
    {
        (HorizontalContentAlignment, Content) = (HorizontalAlignment.Stretch, all);
        Loaded += (_, _) => { if (App.Updates is { } u) { u.Changed += Draw; Draw(); } };
        Unloaded += (_, _) => { if (App.Updates is { } u) u.Changed -= Draw; };
    }

    private void Draw()
    {
        if (App.Updates is not { } u) return;
        all.Children.Clear();
        all.Children.Add(Parts.Head("Updates"));
        var (said, act) = u.State switch
        {
            UpdateState.Checking => ("Looking for a new version", (FrameworkElement)new ProgressRing { Width = 18, Height = 18 }),
            UpdateState.Getting g => ($"Getting {g.Version}. Eevee closes and opens again.", new ProgressRing { Width = 18, Height = 18 }),
            UpdateState.Found f => ($"Version {f.Release.Version} is out", App.CanUpdate ? Look.Press("Update now", () => App.Try(() => u.Install()), true) : Look.Press("Get it", () => App.Web("https://github.com/Maestro2903/eevee/releases/latest"), true)),
            UpdateState.Failed f => (f.Why, Look.Press("Try again", () => App.Try(u.Check))),
            UpdateState.Newest => ("This is the newest version", Look.Press("Check", () => App.Try(u.Check))),
            _ => ("", Look.Press("Check", () => App.Try(u.Check))),
        };
        all.Children.Add(Parts.Row("Eevee " + u.Version, said, act));
        if (App.CanUpdate) all.Children.Add(Parts.Row("Update by itself", "While you aren’t using it.", Parts.Switch("Update by itself", u.Itself, on => u.Itself = on)));
        Parts.Gather(all);
    }
}
