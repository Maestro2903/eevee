using System.Text.Json.Nodes;

namespace Eevee;

internal sealed class Reach
{
    private readonly Assistant it;
    private readonly Prefs prefs;
    private readonly string folder;
    private readonly Hands hands;
    private BrowserWindow? browser;

    public Reach(Assistant it, Prefs prefs, string folder)
    {
        (this.it, this.prefs, this.folder) = (it, prefs, folder);
        hands = new Hands(() => it.Signal("hands_stopped"));
        it.Answer("capture", async _ =>
        {
            var s = await Eyes.Whole();
            return new JsonObject { ["image"] = s.Image, ["shot"] = s.Id, ["width"] = s.Width, ["height"] = s.Height, ["circled"] = false };
        });
        it.Answer("marks", _ => Task.FromResult(new JsonObject { ["drawn"] = 0 }));
        it.Answer("hands_begin", async e => { var name = await hands.Begin(e.Text("app")); it.Uses(name); return new JsonObject { ["ok"] = true, ["app"] = name }; });
        it.Answer("hands_see", async e =>
        {
            try
            {
                var region = e["region"] is JsonArray { Count: 4 } r ? r.Select(v => v is JsonValue n && n.TryGetValue<double>(out var d) ? (int)d : -1).ToList() : null;
                var s = await hands.See(region);
                return new JsonObject { ["image"] = s.Image, ["width"] = s.Width, ["height"] = s.Height };
            }
            catch (OperationCanceledException) { return new JsonObject { ["stopped"] = true }; }
        });
        it.Answer("hands_do", e => hands.Act(e.Text("action"), e.Inside("input") ?? [], e.Yes("sure") ? e.Text("was") : null));
        it.Answer("browse", e => Browser().Act(e));
        it.Others += e => { if (e.Text("type") == "hands_over") { hands.End(); it.Uses(""); } };
        it.Changed += p => { if (p.HasFlag(Part.Setup) && it.Setup != Setup.Ready) { if (hands.Uses) { hands.End(); it.Uses(""); } browser?.Leave(); } };
    }

    public void StopHands() => hands.Stop();
    public BrowserWindow Browser() => browser ??= Made();
    private BrowserWindow Made() { var b = new BrowserWindow(Path.Combine(folder, "Browser"), () => it.Signal("browse_stop")); b.Root.RequestedTheme = MainWindow.Wanted(prefs); return b; }
    public void ShowBrowser() => Browser().Front(true);
    public void Theme(Microsoft.UI.Xaml.ElementTheme which) { if (browser is { } b) b.Root.RequestedTheme = which; }
    public void Quit() { hands.End(); browser?.Quit(); browser = null; }
}
