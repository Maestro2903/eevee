using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Eevee;

public enum Feeling { Love, Laugh, Sad, Angry, Surprised, Sleepy, No, Yes, Music, Curious, Happy }

public sealed record Computer(string Name, string Address);

public sealed record Coder(string Id, string Name, bool Here, string Get);

public static partial class Feelings
{
    private static readonly (Feeling Of, Regex Signs)[] All = [.. new[]
    {
        (Feeling.Sad, @"not (?:so |very |that |really )?(?:good|great|happy|fine|okay|well|nice)|(?:isn't|wasn't|don't feel|didn't go) (?:good|great|well)|don't like|unhappy"),
        (Feeling.Love, @"(?:love|adore) (?:you|u|it|this|that)|i love|good (?:girl|boy|bot)|you're (?:the best|amazing|awesome|cute|perfect)|miss(?:ed)? you|cutie|sweet"),
        (Feeling.Laugh, @"ha(?:ha)+|lol|lmao|rofl|funny|hilarious|joke|jokes|laugh(?:ing)?"),
        (Feeling.Angry, @"angry|mad|furious|annoy(?:ed|ing)|irritat(?:ed|ing)|hate|stupid|idiot|shut up|useless|fuck(?:ing|ed)?|shit|bullshit|damn"),
        (Feeling.Sad, @"sad|sorry|cry(?:ing)?|upset|depressed|lonely|alone|hurts?|tired of|failed|fail|lost|died|dead|rejected|broke(?:n)?|worst|terrible|awful|bad (?:day|news)|stressed|worried|scared|kill me"),
        (Feeling.Surprised, @"wow|whoa|omg|oh my god|no way|what the (?:hell|heck)|really|seriously|unbelievable|crazy|insane|guess what|surprise"),
        (Feeling.Sleepy, @"sleep(?:y|ing)?|tired|exhausted|good ?night|yawn|bed ?time|nap"),
        (Feeling.Music, @"music|songs?|play|spotify|sing|dance|playlist|beat"),
        (Feeling.Yes, @"yes|yeah|yep|yup|exactly|correct|that's right|send it|do it|go ahead"),
        (Feeling.No, @"no|nope|nah|don't|stop|cancel|never ?mind|wrong"),
        (Feeling.Happy, @"happy|good|great|nice|awesome|amazing|perfect|excellent|super|semma|thanks?|thank you|nandri|got (?:the|a) (?:job|offer|internship)|won|win|passed|congrat(?:s|ulations)|hi|hello|hey|good (?:morning|afternoon|evening)|yay"),
        (Feeling.Curious, @"what|who|where|when|why|how|which|find|search|look|show|tell me|check|open|unlock"),
    }.Select(s => (s.Item1, new Regex($@"\b(?:{s.Item2})\b", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)))];

    public static Feeling? In(string text)
    {
        var said = text.Replace('’', '\'');
        foreach (var (of, signs) in All) if (signs.IsMatch(said)) return of;
        return null;
    }
}

public sealed partial class Assistant
{
    [GeneratedRegex(@"\A(?:[A-Za-z0-9_][A-Za-z0-9._\-]*@)?[A-Za-z0-9][A-Za-z0-9._\-]*(?::\d{1,5})?\z", RegexOptions.ECMAScript)] private static partial Regex Addressed();

    public bool Captions { get => prefs.Yes("captions", true); set { prefs.Set("captions", value); if (!value) Caption = ""; Say(Part.Voice); } }
    public bool ExpectsNames { get => prefs.Yes("expectsNames", true); set { prefs.Set("expectsNames", value); SendSpeech(); } }
    public bool SharesMic { get => prefs.Yes("sharesMic"); set { prefs.Set("sharesMic", value); _ = Listen(); } }
    public Func<bool> OthersListen { get; set; } = () => false;
    public void LookAtMic() { if (SharesMic && Ready && line is null && !Dictating && OthersListen()) _ = Listen(); }
    public bool LeftToOthers { get; private set; }
    public Feeling? Feels { get; private set; }
    private int feeling;

    public void Feel(string text)
    {
        if (Feelings.In(text) is not { } now) return;
        Feels = now;
        var mine = ++feeling;
        Say(Part.Phase);
        later(TimeSpan.FromSeconds(2.6), () => { if (mine != feeling) return; Feels = null; Say(Part.Phase); });
    }

    public IReadOnlyList<Computer> Computers => [.. (Json.Read(prefs.Text("computers"))?.Objects("items") ?? []).Select(c => new Computer(c.Text("name"), c.Text("address"))).Where(c => c.Name.Length > 0 && Addressed().IsMatch(c.Address))];

    public bool AddComputer(string name, string address)
    {
        (name, address) = (name.Trim(), address.Trim());
        if (name.Length is 0 or > 60 || !Addressed().IsMatch(address) || Computers.Any(c => c.Name.Equals(name, StringComparison.OrdinalIgnoreCase))) return false;
        KeepComputers([.. Computers, new(name, address)]);
        return true;
    }

    public void RemoveComputer(Computer c) => KeepComputers([.. Computers.Where(x => x != c)]);
    private static JsonArray Listed(IEnumerable<Computer> all) => new([.. all.Select(c => (JsonNode)new JsonObject { ["name"] = c.Name, ["address"] = c.Address })]);
    private void KeepComputers(IReadOnlyList<Computer> all) { prefs.Set("computers", new JsonObject { ["items"] = Listed(all) }.ToJsonString()); SendComputers(); Say(Part.Extras); }
    private void SendComputers() => brain.Send("computers", new JsonObject { ["items"] = Listed(Computers) });

    public IReadOnlyList<string> FoundFiles { get; private set; } = [];
    private int finding;

    public void FindAll(string query)
    {
        Find(query);
        var mine = ++finding;
        if (Query.Length < 2) { FoundFiles = []; return; }
        later(TimeSpan.FromMilliseconds(250), () => { if (mine == finding) brain.Send("find", new JsonObject { ["query"] = Query }); });
    }

    private bool FromMore(JsonObject e)
    {
        if (e.Text("type") == "coders")
        {
            Coders = [.. e.Objects("items").Select(c => new Coder(c.Text("id"), c.Text("name"), c.Yes("here"), c.Text("get"))).Where(c => c.Name.Length > 0 && c.Get.StartsWith("https://", StringComparison.Ordinal))];
            (CodersReady, CodersWait) = (e.Yes("ready"), false);
            Say(Part.Tools);
            return true;
        }
        if (e.Text("type") != "found") return false;
        if (e.Text("query") == Query) { FoundFiles = [.. e.Objects("items").Select(i => i.Text("path")).Where(p => p.Length > 0).Take(20)]; Say(Part.Found); }
        return true;
    }

    public string? Fixable => Overlaid && mine is null && moments.LastOrDefault(m => m.What is What.Mine or What.Eevee)?.What is What.Mine or What.Eevee ? (moments.LastOrDefault(m => m.What is What.Mine)?.What as What.Mine)?.Text : null;

    public IReadOnlyList<Coder> Coders { get; private set; } = [];
    public bool CodersReady { get; private set; }
    public bool CodersWait { get; private set; }
    public void LookForCoders() => brain.Send("coders");
    public void SetUpCoders(bool on) { CodersWait = true; brain.Send("coders_set_up", new JsonObject { ["on"] = on }); Say(Part.Tools); }

    public void CloseAll()
    {
        pinned.Clear();
        floating = [];
        Say(Part.Voice);
    }
}
