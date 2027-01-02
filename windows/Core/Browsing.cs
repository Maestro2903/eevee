using System.Text.Json.Nodes;

namespace Eevee;

public interface IPage
{
    string Failed { get; set; }
    string Said { get; set; }
    bool Opened { get; }
    bool Loading { get; }
    string Live { get; }
    Task Begin(string goal);
    Task End();
    Task Go(string url);
    Task Back();
    Task<JsonNode?> Js(string body, JsonObject? given = null);
    Task<string> Seen(int quality);
    Task<bool> HandOver(string why);
    void Finish(int turn);
    int Turns { get; }
}

public sealed class Browsing(IPage page)
{
    private string asked = "";

    public static JsonObject No(string why) => new() { ["problem"] = why };
    private static JsonObject Ok => new() { ["ok"] = true };
    private static JsonObject Stopped => new() { ["stopped"] = true };

    private async Task Settled(bool quick)
    {
        await Task.Delay(quick ? 40 : 250);
        for (var i = 0; i < 115 && page.Loading; i++) await Task.Delay(120);
        double last = -1;
        for (var i = 0; i < 32; i++)
        {
            var now = (await page.Js("return document.body ? document.body.innerText.length : 0") as JsonValue)?.TryGetValue<double>(out var n) == true ? n : 0;
            if (now > 0 && (now == last || i > 6)) break;
            last = now;
            await Task.Delay(quick ? 40 : 250);
        }
    }

    private async Task<JsonObject> Page(int at)
    {
        if (page.Failed.Length > 0) return No(page.Failed);
        if (await page.Js(Script.Read, new JsonObject { ["from"] = at }) is not JsonObject seen) return No("The page didn’t load.");
        if (page.Said.Length > 0) seen["said"] = page.Said;
        return new JsonObject { ["ok"] = true, ["page"] = seen };
    }

    public async Task<JsonObject> Act(JsonObject e, bool quick = false)
    {
        var (n, sure) = (e.Whole("n") ?? -1, e.Has("was") ? e.Text("was") : null);
        switch (e.Text("do"))
        {
            case "glimpse": return new JsonObject { ["image"] = await page.Seen(45) };
            case "live": return new JsonObject { ["url"] = page.Live, ["turn"] = page.Turns };
            case "done": page.Finish(e.Whole("turn") ?? -1); return Ok;
            case "begin": try { await page.Begin(e.Text("goal") is { Length: > 0 } g ? g : "Working"); return Ok; } catch (SignInProblem p) { return No(p.Message); }
            case "end": await page.End(); return Ok;
        }
        (page.Failed, page.Said) = ("", "");
        switch (e.Text("do"))
        {
            case "go":
                if (!Rules.Openable(e.Text("url"))) return No("That address can’t be opened here.");
                await page.Go(new Uri(e.Text("url")).AbsoluteUri);
                break;
            case "back": await page.Back(); break;
            case "click" or "fill":
                var (filling, enter) = (e.Text("do") == "fill", e.Yes("enter"));
                var thing = Thing.Of(await page.Js(Script.About, new JsonObject { ["n"] = n }) as JsonObject);
                if (!page.Opened) return Stopped;
                switch (filling ? Rules.Fill(thing, enter) : Rules.Click(thing))
                {
                    case Verdict.No no: return No(no.Why);
                    case Verdict.Ask ask when sure != ask.Label || asked != thing.Raw: asked = thing.Raw; return new JsonObject { ["confirm"] = ask.Label };
                }
                asked = "";
                if (await page.Js(filling ? Script.Fill : Script.Click, filling ? new JsonObject { ["n"] = n, ["raw"] = thing.Raw, ["text"] = e.Text("text"), ["enter"] = enter } : new JsonObject { ["n"] = n, ["raw"] = thing.Raw }) is JsonValue did && did.ToString() is { } how && how != "ok") return No(how);
                break;
            case "choose": if (await page.Js(Script.Choose, new JsonObject { ["n"] = n, ["text"] = e.Text("text") }) is JsonValue c && c.ToString() is { } why && why != "ok") return No(why); break;
            case "read": break;
            case "look": return await page.Seen(60) is { Length: > 0 } image ? new JsonObject { ["ok"] = true, ["image"] = image } : No("The page couldn’t be drawn.");
            case "hand_over": if (!await page.HandOver(e.Text("why") is { Length: > 0 } t ? t : "Your turn")) return Stopped; break;
            default: return No("Eevee’s browser can’t do that.");
        }
        if (!page.Opened) return Stopped;
        await Settled(quick);
        return await Page(e.Whole("from") ?? 0);
    }
}
