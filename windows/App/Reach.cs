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
            var s = shot = await Eyes.Whole(board?.Circled);
            return new JsonObject { ["image"] = s.Image, ["shot"] = s.Id, ["width"] = s.Width, ["height"] = s.Height, ["circled"] = s.Circled };
        });
        it.Answer("marks", async e => new JsonObject { ["drawn"] = board is { } b && shot is { } s && e.Whole("shot") == s.Id ? await b.Show(Marks(e, s), Zoom(s)) : 0 });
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
        it.Others += e =>
        {
            switch (e.Text("type"))
            {
                case "hands_over": hands.End(); it.Uses(""); break;
                case "lesson": if (board is { } b && shot is { } s && e.Whole("shot") == s.Id) _ = b.Show(Marks(e, s), Zoom(s), new Lesson(e.Whole("step") ?? 1, e.Text("text"), e.Yes("finished"))); break;
                case "lesson_over": board?.Over(); break;
                case "draw_mode": board?.Ink(); break;
            }
        };
        it.Changed += p => { if (p.HasFlag(Part.Setup) && it.Setup != Setup.Ready) { if (hands.Uses) { hands.End(); it.Uses(""); } browser?.Leave(); } };
    }

    private Shot? shot;
    private Board? board;
    public Board? Board { get => board; set => board = value; }
    private static double Zoom(Shot s) => Eyes.Zoom(s.Screen);
    private static IReadOnlyList<Mark> Marks(JsonObject e, Shot s) { var zoom = Zoom(s); return Mark.Of(e, (x, y) => s.Place(x, y) is { } p ? (p.X / zoom, p.Y / zoom) : null); }
    public void StopHands() => hands.Stop();
    public BrowserWindow Browser() => browser ??= Made();
    private BrowserWindow Made() { var b = new BrowserWindow(Path.Combine(folder, "Browser"), () => it.Signal("browse_stop")); b.Root.RequestedTheme = MainWindow.Wanted(prefs); return b; }
    public void ShowBrowser() => Browser().Front(true);
    public void Theme(Microsoft.UI.Xaml.ElementTheme which) { if (browser is { } b) b.Root.RequestedTheme = which; }
    public void Quit() { hands.End(); board?.Quit(); browser?.Quit(); browser = null; }
}
