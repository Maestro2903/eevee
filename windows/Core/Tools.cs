using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Eevee;

public sealed partial record Plug(string Id, string Name, string Url, string Token, string Command, IReadOnlyList<string> Args, IReadOnlyDictionary<string, string> Env, IReadOnlyDictionary<string, string> Headers, bool On, IReadOnlyList<string> Allowed, IReadOnlyDictionary<string, string> Secrets)
{
    private static readonly IReadOnlyDictionary<string, string> None = new Dictionary<string, string>();

    [GeneratedRegex("KEY|TOKEN|SECRET|PASS|AUTH|CREDENTIAL|COOKIE", RegexOptions.IgnoreCase)] private static partial Regex Hidden();
    [GeneratedRegex(@"\A(~|[A-Za-z]:\\|https?://[^@?]*\z)")] private static partial Regex Harmless();
    [GeneratedRegex(@"://[^/@\s]{1,300}@")] private static partial Regex Within();
    [GeneratedRegex(@"@[\w.]{1,40}\z")] private static partial Regex Version();
    [GeneratedRegex(@"\A[A-Z0-9_]{1,80}=")] private static partial Regex Setting();

    public static Plug At(string name, string url, string token = "", IReadOnlyDictionary<string, string>? headers = null) => new(Guid.NewGuid().ToString(), name, url, token, "", [], None, headers ?? None, true, [], None);
    public static Plug Runs(string name, string command, IReadOnlyList<string> args, IReadOnlyDictionary<string, string>? env = null) => new(Guid.NewGuid().ToString(), name, "", "", command, args, env ?? None, None, true, [], None);

    public string Line => Command.Length > 0 ? string.Join(" ", [Command, .. Args]) : Url;
    public IReadOnlyList<string> Sets => [.. Env.OrderBy(e => e.Key, StringComparer.Ordinal).Select(e => $"{e.Key}={(Hidden().IsMatch(e.Key) && !Harmless().IsMatch(e.Value) ? "(hidden)" : Within().Replace(e.Value, "://(hidden)@"))}")];

    private static JsonObject All(IReadOnlyDictionary<string, string> d) { var o = new JsonObject(); foreach (var (k, v) in d) o[k] = v; return o; }
    private static Dictionary<string, string> Texts(JsonObject? d) => d?.Where(p => p.Value is JsonValue v && v.GetValueKind() == JsonValueKind.String).ToDictionary(p => p.Key, p => p.Value!.GetValue<string>()) ?? [];

    public JsonObject Sent()
    {
        var d = new JsonObject { ["id"] = Id, ["name"] = Name, ["on"] = On, ["allowed"] = new JsonArray([.. Allowed.Select(a => (JsonNode)a)]), ["secrets"] = All(Secrets) };
        if (Url.Length > 0) (d["url"], d["token"], d["headers"]) = (Url, Token, All(Headers)); else (d["command"], d["args"], d["env"]) = (Command, new JsonArray([.. Args.Select(a => (JsonNode)a)]), All(Env));
        return d;
    }

    public static Plug? Of(JsonObject d) => d.Text("id").Length == 0 || d.Text("name").Length == 0 || d.Text("url").Length == 0 && d.Text("command").Length == 0 ? null
        : new(d.Text("id"), d.Text("name"), d.Text("url"), d.Text("token"), d.Text("command"), d.Texts("args"), Texts(d.Inside("env")), Texts(d.Inside("headers")), !d.Has("on") || d.Yes("on"), d.Texts("allowed"), Texts(d.Inside("secrets")));

    public override string ToString() => $"{Name} {On} {string.Join(",", Allowed)}";

    private const string NoAddress = "The address has to begin with https, unless it’s in your own home network.", NoSettings = "Those settings couldn’t be read. Copy them again, with every bracket.";

    public static bool Safe(string url) => Uri.TryCreate(url, UriKind.Absolute, out var u) && u.Host.Length > 0 && u.UserInfo.Length == 0 && (u.Scheme == "https" || Service.SafeAddress($"{u.Scheme}://{u.Host}") is not null);

    public static IReadOnlyList<Plug> Read(string given, string name = "")
    {
        var (text, named) = (given.Trim(), name.Trim());
        if (text.Length == 0) throw new SignInProblem("Paste its address, its command or its settings.");
        if (text[0] is '{' or '"')
        {
            var d = Json.Read(text[0] == '{' ? text : "{" + text + "}") ?? throw new SignInProblem(NoSettings);
            var all = d.Inside("mcpServers") ?? d.Inside("servers") ?? (d.Has("command") || d.Has("url") ? new JsonObject { [""] = d.DeepClone() } : d);
            var found = all.OrderBy(p => p.Key, StringComparer.Ordinal).Select(p => p.Value is JsonObject s ? From(s, named.Length == 0 || all.Count > 1 ? Tidy(p.Key) : named) : null).OfType<Plug>().ToList();
            return found.Count > 0 ? found : throw new SignInProblem(NoSettings);
        }
        if (text.Contains("://", StringComparison.Ordinal)) return Safe(text) && !text.Any(char.IsWhiteSpace) ? [At(named.Length > 0 ? named : Where(text), text)] : throw new SignInProblem(NoAddress);
        var (words, env) = (Split(text), new Dictionary<string, string>());
        while (words.Count > 0 && Setting().IsMatch(words[0])) { var pair = words[0].Split('=', 2); env[pair[0]] = pair[1]; words.RemoveAt(0); }
        if (words.Count == 0) throw new SignInProblem("Paste its address, its command or its settings.");
        var last = words.Skip(1).FirstOrDefault(w => w[..Math.Min(1, w.Length)] is not ("-" or "/" or "") && w != "run" && w.Any(char.IsLetter) && Tidy(w).Length > 0) ?? words[0];
        return [Runs(named.Length > 0 ? named : Tidy(last), words[0], words[1..], env)];
    }

    private static string One(JsonNode? value) => value is JsonValue v ? v.GetValueKind() switch { JsonValueKind.String => v.GetValue<string>(), JsonValueKind.True => "true", JsonValueKind.False => "false", JsonValueKind.Number => v.ToJsonString(), _ => throw new SignInProblem(NoSettings) } : throw new SignInProblem(NoSettings);
    private static Dictionary<string, string> Every(JsonObject s, string key) => !s.Has(key) ? [] : s[key] is JsonObject o ? o.ToDictionary(p => p.Key, p => One(p.Value)) : throw new SignInProblem(NoSettings);

    private static Plug? From(JsonObject s, string called)
    {
        var url = s.Text("url") is { Length: > 0 } u ? u : s.Text("serverUrl");
        if (url.Length > 0 && Safe(url))
        {
            var (token, rest) = ("", new Dictionary<string, string>());
            foreach (var (k, v) in Every(s, "headers")) if (k.Equals("authorization", StringComparison.OrdinalIgnoreCase) && v.StartsWith("bearer ", StringComparison.OrdinalIgnoreCase)) token = v[7..]; else rest[k] = v;
            return At(called.Length > 0 ? called : Where(url), url, token, rest);
        }
        if (s.Text("command") is not { Length: > 0 } command) return null;
        IReadOnlyList<string> args = !s.Has("args") ? [] : s["args"] is JsonArray a ? [.. a.Select(One)] : throw new SignInProblem(NoSettings);
        return Runs(called.Length > 0 ? called : Tidy(command), command, args, Every(s, "env"));
    }

    public static string Tidy(string name)
    {
        var bare = Version().Replace(name.Split('/', '\\').Last(p => p.Length > 0 || name.Trim('/', '\\').Length == 0), "");
        return string.Join(" ", bare.Split('-', '_', ' ', '.').Where(w => w.Length > 0 && w.ToLowerInvariant() is not ("mcp" or "server" or "py" or "js" or "exe")).Select(w => char.ToUpperInvariant(w[0]) + w[1..]));
    }

    private static string Where(string url) => Tidy(new Uri(url).Host.Split('.').FirstOrDefault(p => p is not ("mcp" or "www" or "api" or "ai")) ?? "Service");

    private static List<string> Split(string line)
    {
        var (all, now, quote, started) = (new List<string>(), new StringBuilder(), '\0', false);
        foreach (var c in line)
        {
            if (quote != '\0') { if (c == quote) quote = '\0'; else now.Append(c); }
            else if (c is '"' or '\'') (quote, started) = (c, true);
            else if (char.IsWhiteSpace(c)) { if (started || now.Length > 0) { all.Add(now.ToString()); now.Clear(); started = false; } }
            else now.Append(c);
        }
        if (started || now.Length > 0) all.Add(now.ToString());
        return all;
    }

    public static Plug Home(string address, string token)
    {
        var (given, kept) = (address.Trim(), token.Trim());
        var full = given.Contains("://", StringComparison.Ordinal) ? given : "http://" + given;
        if (!Safe(full)) throw new SignInProblem(NoAddress);
        if (kept.Length < 20) throw new SignInProblem("Paste the whole access token.");
        return At("Home Assistant", new Uri(full).GetLeftPart(UriPartial.Authority) + "/api/mcp", kept);
    }

    public static readonly IReadOnlyList<(string Name, string Url)> Known = [("Notion", "https://mcp.notion.com/mcp"), ("Todoist", "https://ai.todoist.net/mcp"), ("Linear", "https://mcp.linear.app/mcp"), ("Jira and Confluence", "https://mcp.atlassian.com/v1/mcp"), ("Miro", "https://mcp.miro.com"), ("Swiggy", "https://mcp.swiggy.com/food")];
}

public sealed record PlugTool(string Name, string Title, string About, bool Reads, string Mark);
public sealed record PlugState(string State, string Problem, IReadOnlyList<PlugTool> Tools);

public sealed record Skill(string Id, string Name, string About, string How, bool On)
{
    public static Skill Empty => new("", "", "", "", true);
    public static Skill? Of(JsonObject d) => d.Text("name").Length == 0 ? null : new(d.Text("id"), d.Text("name"), d.Text("about"), d.Text("how"), !d.Has("on") || d.Yes("on"));
    public bool Ready => Name.Trim().Length > 0 && How.Trim().Length > 0;
    public static readonly IReadOnlyList<Skill> Ideas =
    [
        new("", "Weekly report", "When I ask for my weekly report.", "1. Look at this week’s calendar and at the emails I sent.\n2. Write what got done, what’s open and what comes next, in three short parts.\n3. Use plain words and no more than 200 words.", true),
        new("", "Reply like me", "When I ask you to answer an email.", "1. Read the whole conversation first.\n2. Keep it under five sentences.\n3. If they ask for a date, look at my calendar and offer two times.", true),
        new("", "Study with me", "When I say I want to study or be quizzed.", "1. Ask which subject, once.\n2. Ask me one question at a time and wait.\n3. If I’m wrong, give a hint before the answer.\n4. After ten questions, tell me what to look at again.", true),
    ];
}

public sealed record Watch(string Id, string Said, string Why, string Last, bool On)
{
    public static Watch? Of(JsonObject d) => d.Text("id").Length == 0 || d.Text("said").Length == 0 ? null : new(d.Text("id"), d.Text("said"), d.Text("why"), d.Inside("last")?.Text("line") ?? "", d.Yes("on"));
}

public sealed record Word(int Id, string Heard, string Meant);
public sealed record Chats(bool Connected, bool Linked, string Name, string Code, string Problem, bool Asked) { public static readonly Chats Off = new(false, false, "", "", "", false); }

public sealed partial class Assistant
{
    private readonly List<Plug> plugs = [];
    private readonly Dictionary<string, PlugState> plugStates = [];
    private bool savingSkill;

    public IReadOnlyList<Plug> Plugs => plugs;
    public PlugState? StateOf(Plug p) => plugStates.GetValueOrDefault(p.Id);
    public IReadOnlyList<Skill> Skills { get; private set; } = [];
    public Skill? Shaping { get; private set; }
    public string? SkillProblem { get; private set; }
    public IReadOnlyList<Watch> Watches { get; private set; } = [];
    public IReadOnlyList<Word> Vocabulary { get; private set; } = [];
    public Chats WhatsApp { get; private set; } = Chats.Off;
    public Chats Instagram { get; private set; } = Chats.Off;
    public IReadOnlyDictionary<string, string> Prices { get; private set; } = new Dictionary<string, string>();
    public event Action<byte[]>? Plays;
    public event Action<string, string>? Tells;

    public static readonly IReadOnlyList<(string Id, string Name)> NewsKinds = [("off", "Off"), ("who", "Say who it’s from"), ("all", "Read it aloud")];
    public string News { get => prefs.Text("news", "off"); set { prefs.Set("news", value); SendNews(); } }
    public bool NewsGroups { get => prefs.Yes("newsGroups"); set { prefs.Set("newsGroups", value); SendNews(); } }
    public bool NewsInstagram { get => prefs.Yes("newsInstagram"); set { prefs.Set("newsInstagram", value); SendNews(); } }
    public bool NewsAsks { get => prefs.Yes("newsAsks"); set { prefs.Set("newsAsks", value); SendNews(); } }
    public bool Explicit { get => prefs.Yes("explicit"); set { prefs.Set("explicit", value); SendNews(); } }

    private void SendNews() { brain.Send("news", new JsonObject { ["how"] = News, ["groups"] = NewsGroups, ["instagram"] = NewsInstagram, ["asks"] = NewsAsks, ["explicit"] = Explicit }); Say(Part.Tools); }
    private void TellPlugs() => brain.Send("plugs", new JsonObject { ["items"] = new JsonArray([.. plugs.Select(p => (JsonNode)p.Sent())]) });

    private void KeepPlugs(bool tell = true)
    {
        if (safe?.Write("plugs", plugs.Count == 0 ? "" : new JsonObject { ["items"] = new JsonArray([.. plugs.Select(p => (JsonNode)p.Sent())]) }.ToJsonString()) == false) Report("Windows didn’t keep that. Try again.");
        if (tell) TellPlugs();
        Say(Part.Tools);
    }

    private void StartTools()
    {
        plugs.Clear();
        plugs.AddRange((Json.Read(safe?.Read("plugs") ?? "")?.Objects("items") ?? []).Select(Plug.Of).OfType<Plug>());
        TellPlugs();
        SendNews();
    }

    public void AddPlugs(IReadOnlyList<Plug> all)
    {
        if (NoKeys()) return;
        foreach (var p in all)
        {
            var (name, n) = (p.Name, 2);
            while (plugs.Any(x => x.Name.Equals(name, StringComparison.OrdinalIgnoreCase))) name = $"{p.Name} {n++}";
            plugs.Add(p with { Name = name });
        }
        KeepPlugs();
        foreach (var p in all.Where(p => p.Url.Length > 0 && p.Token.Length == 0 && !p.Headers.Keys.Any(k => k.Contains("auth", StringComparison.OrdinalIgnoreCase) || k.Contains("key", StringComparison.OrdinalIgnoreCase) || k.Contains("token", StringComparison.OrdinalIgnoreCase)))) SignIn(p);
    }

    public void SignIn(Plug p) => brain.Send("plug_sign_in", new JsonObject { ["id"] = p.Id });
    public void RemovePlug(Plug p) { if (NoKeys()) return; plugs.RemoveAll(x => x.Id == p.Id); plugStates.Remove(p.Id); KeepPlugs(); }
    public void Turn(Plug p, bool on) { if (!on) plugStates.Remove(p.Id); Change(p.Id, x => x with { On = on }); }
    public void Allow(Plug p, PlugTool t, bool on) { if (t.Mark.Length > 0) Change(p.Id, x => x with { Allowed = on ? [.. x.Allowed.Where(a => a != t.Mark), t.Mark] : [.. x.Allowed.Where(a => a != t.Mark)] }); }
    private void Change(string id, Func<Plug, Plug> how, bool tell = true) { var i = plugs.FindIndex(x => x.Id == id); if (i < 0 || KeysAway) return; plugs[i] = how(plugs[i]); KeepPlugs(tell); }

    public string Says(Plug p)
    {
        if (!p.On) return "Off";
        var s = StateOf(p);
        return s?.State switch
        {
            "on" => s.Tools.Count == 1 ? "Works, with 1 tool" : $"Works, with {s.Tools.Count} tools",
            "signing" => "Finish signing in, in your browser",
            "sign_in" => s.Problem.Length > 0 ? s.Problem : "Needs you to sign in",
            "failed" => s.Problem.Length > 0 ? s.Problem : "It couldn’t be reached",
            _ => p.Url.Length > 0 ? "Connecting" : "Starting. The first time takes a minute",
        };
    }

    public void Shape(Skill? s) { (Shaping, SkillProblem) = (s, null); Say(Part.Tools); }
    public void Save(Skill s) { (Shaping, savingSkill) = (s, true); brain.Send("skill_save", new JsonObject { ["id"] = s.Id, ["name"] = s.Name, ["about"] = s.About, ["how"] = s.How }); }
    public void Turn(Skill s, bool on) => brain.Send("skill_turn", new JsonObject { ["id"] = s.Id, ["on"] = on });
    public void Remove(Skill s) => brain.Send("skill_remove", new JsonObject { ["id"] = s.Id });
    public void BringSkill(string path) => brain.Send("skill_bring", new JsonObject { ["path"] = path });
    public void FetchSkill(string link) { SkillProblem = null; brain.Send("skill_fetch", new JsonObject { ["address"] = link.Trim() }); Say(Part.Tools); }
    public void Turn(Watch w, bool on) => brain.Send("watch_turn", new JsonObject { ["id"] = w.Id, ["on"] = on });
    public void Remove(Watch w) => brain.Send("watch_remove", new JsonObject { ["id"] = w.Id });
    public void Learn(string meant, string heard) { if (meant.Trim().Length > 0) brain.Send("add_word", new JsonObject { ["meant"] = meant.Trim(), ["heard"] = heard.Trim() }); }
    public void Forget(Word w) => brain.Send("forget_word", new JsonObject { ["id"] = w.Id });
    public void HearVoice(string id) => brain.Send("voice_sample", new JsonObject { ["voice"] = id });
    public void ConnectWhatsApp() { WhatsApp = WhatsApp with { Asked = true, Problem = "" }; brain.Send("whatsapp_connect"); Say(Part.Tools); }
    public void DisconnectWhatsApp() { WhatsApp = Chats.Off; brain.Send("whatsapp_disconnect"); Say(Part.Tools); }
    public bool InstagramBusy { get; private set; }
    public void ConnectInstagram(string? session)
    {
        InstagramBusy = session is not null;
        if (session is not null) brain.Send("instagram_connect", new JsonObject { ["session"] = session });
        Say(Part.Tools);
    }

    public void DisconnectInstagram() => brain.Send("instagram_disconnect");

    public void AnswerIn(Card card, string mood)
    {
        var data = (JsonObject)card.Data.DeepClone();
        (data["writing"], data["problem"]) = (mood, "");
        cards[card.Id] = card with { Data = data };
        brain.Send("reply_mood", new JsonObject { ["id"] = card.Id, ["mood"] = mood });
        Say(Part.Cards);
    }

    private bool FromTools(JsonObject e)
    {
        switch (e.Text("type"))
        {
            case "plugs":
                foreach (var one in e.Objects("items"))
                {
                    var (id, tools) = (one.Text("id"), one.Objects("tools").Where(t => t.Text("name").Length > 0).Select(t => new PlugTool(t.Text("name"), t.Text("title") is { Length: > 0 } n ? n : t.Text("name"), t.Text("about"), t.Yes("reads"), t.Text("mark"))).ToList());
                    if (plugs.Find(p => p.Id == id && p.On) is null) continue;
                    plugStates[id] = new(one.Text("state"), one.Text("problem"), tools.Count > 0 ? tools : plugStates.GetValueOrDefault(id)?.Tools ?? []);
                }
                break;
            case "plug_secret":
                if (e.Text("key") is { Length: > 0 } key) Change(e.Text("id"), p => { var all = new Dictionary<string, string>(p.Secrets); if (e.Text("value").Length == 0) all.Remove(key); else all[key] = e.Text("value"); return p with { Secrets = all }; }, false);
                break;
            case "open_link": if (Plug.Safe(e.Text("url"))) browser(e.Text("url")); return true;
            case "skills":
                (Skills, SkillProblem) = ([.. e.Objects("items").Select(Skill.Of).OfType<Skill>()], e.Text("problem") is { Length: > 0 } p1 ? p1 : null);
                if (SkillProblem is null && savingSkill) Shaping = null;
                savingSkill = false;
                break;
            case "skill_found": if (e.Inside("skill") is { } found && Skill.Of(found) is { } skill) Shaping = skill; else SkillProblem = e.Text("problem"); break;
            case "watches": Watches = [.. e.Objects("items").Select(Watch.Of).OfType<Watch>()]; break;
            case "vocabulary": Vocabulary = [.. e.Objects("items").Where(w => w.Whole("id") is not null && w.Text("meant").Length > 0).Select(w => new Word(w.Whole("id")!.Value, w.Text("heard"), w.Text("meant")))]; break;
            case "whatsapp": WhatsApp = new(e.Yes("connected"), e.Yes("linked"), e.Text("name"), e.Text("qr"), e.Text("problem"), WhatsApp.Asked && !e.Yes("connected")); break;
            case "instagram": InstagramBusy = false; Instagram = new(e.Yes("connected"), false, e.Text("name"), "", e.Text("problem"), false); break;
            case "prices": Prices = e.Inside("of")?.Where(p => p.Value is JsonValue v && v.GetValueKind() == JsonValueKind.String).ToDictionary(p => p.Key, p => p.Value!.GetValue<string>()) ?? []; Say(Part.Model); return true;
            case "voice_sample": Sound(e); return true;
            case "news":
                if (Talking) return true;
                Tells?.Invoke("Eevee", e.Text("line"));
                Sound(e);
                if (e.Yes("listen")) later(TimeSpan.FromSeconds(WaveSeconds(e.Text("audio")) + 0.5), () => { if (!Talking && Quiet() == "free") Speak(Call.No); });
                return true;
            case "reply_failed":
                if (cards.GetValueOrDefault(e.Text("id")) is { Kind: "reply" } r) { var data = (JsonObject)r.Data.DeepClone(); (data["writing"], data["problem"]) = ("", e.Text("problem")); cards[r.Id] = r with { Data = data }; Say(Part.Cards); }
                return true;
            default: return false;
        }
        Say(Part.Tools);
        return true;
    }

    public static double WaveSeconds(string audio)
    {
        try
        {
            var all = Convert.FromBase64String(audio);
            if (all.Length < 44 || all[0] != 'R') return 0;
            var each = BitConverter.ToUInt32(all, 28);
            return each == 0 ? 0 : Math.Min(60, (all.Length - 44) / (double)each);
        }
        catch (FormatException) { return 0; }
    }

    private void Sound(JsonObject e)
    {
        try { if (e.Text("audio") is { Length: > 0 } audio) Plays?.Invoke(Convert.FromBase64String(audio)); } catch (FormatException) { }
    }
}

public static class InstagramPage
{
    public static bool Belongs(string address) => address == "about:blank" || Uri.TryCreate(address, UriKind.Absolute, out var u) && u.Scheme == "https" && u.IsDefaultPort && u.UserInfo.Length == 0
        && new[] { "instagram.com", "facebook.com" }.Any(h => u.Host == h || u.Host.EndsWith("." + h, StringComparison.Ordinal));
}
