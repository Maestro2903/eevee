using System.Text.Json.Nodes;

namespace Eevee;

internal sealed class Reach
{
    private readonly Assistant it;
    private readonly Prefs prefs;
    private readonly string folder;
    private readonly Hands hands;
    private BrowserWindow? browser;
    private CloudBrowser? cloud;
    private Browsing? acts;
    private LiveWindow? live;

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
        it.Answer("browse", Browses);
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
        it.Changed += p => { if (p.HasFlag(Part.Setup) && it.Setup != Setup.Ready) { if (hands.Uses) { hands.End(); it.Uses(""); } browser?.Leave(); if (cloud is { } c) { Dropped(); _ = c.End(); } } };
    }

    private Shot? shot;
    private int hires;
    private Board? board;
    public Board? Board { get => board; set => board = value; }
    private static double Zoom(Shot s) => Eyes.Zoom(s.Screen);
    private static IReadOnlyList<Mark> Marks(JsonObject e, Shot s) { var zoom = Zoom(s); return Mark.Of(e, (x, y) => s.Place(x, y) is { } p ? (p.X / zoom, p.Y / zoom) : null); }
    private async Task<JsonObject> Browses(JsonObject e)
    {
        var what = e.Text("do");
        if (what == "end") hires++;
        if (what == "begin" && it.Browses is { Cloud: true } place)
        {
            if (cloud is null)
            {
                CloudBrowser hired;
                var mine = ++hires;
                try { hired = await place.Hire(); } catch (SignInProblem p) { return Browsing.No(p.Message); }
                if (hires != mine) { hired.Dispose(); return Browsing.No("The browser was closed."); }
                (cloud, acts) = (hired, new Browsing(hired));
                hired.Ended += () => it.OnMain(() => { if (cloud == hired) { Dropped(); it.Signal("browse_stop"); } });
                hired.Changed += () => it.OnMain(() => { if (cloud == hired && hired.Turn.Length > 0) ShowBrowser(); });
            }
            var used = cloud;
            var began = await acts!.Act(e);
            if (began.Has("problem") && cloud == used) Dropped();
            return began;
        }
        if (acts is null) return await Browser().Act(e);
        if (what != "end") return await acts.Act(e);
        var old = cloud;
        Dropped();
        if (old is not null) await old.End();
        return new JsonObject { ["ok"] = true };
    }

    private void Dropped()
    {
        (cloud, acts) = (null, null);
        var old = live;
        live = null;
        old?.Close();
    }

    public void StopHands() => hands.Stop();
    public BrowserWindow Browser() => browser ??= Made();
    private BrowserWindow Made() { var b = new BrowserWindow(Path.Combine(folder, "Browser"), () => it.Signal("browse_stop")); b.Root.RequestedTheme = MainWindow.Wanted(prefs); return b; }
    public void ShowBrowser()
    {
        if (cloud is null) { Browser().Front(true); return; }
        if (live is null)
        {
            var mine = live = new LiveWindow(cloud, () => it.Signal("browse_stop"), MainWindow.Wanted(prefs));
            mine.Closed += (_, _) => { if (live == mine) live = null; };
        }
        live.Activate();
    }
    public void Theme(Microsoft.UI.Xaml.ElementTheme which) { if (browser is { } b) b.Root.RequestedTheme = which; }
    public void Quit() { hands.End(); board?.Quit(); if (cloud is { } c) { Dropped(); _ = c.End(); } browser?.Quit(); browser = null; }
}
