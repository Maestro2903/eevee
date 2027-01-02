using System.Text.Json.Nodes;

namespace Eevee;

public abstract record KeyState
{
    public sealed record None : KeyState;
    public sealed record Checking : KeyState;
    public sealed record Works(string Hint) : KeyState;
    public sealed record Problem(string Why, bool Billing) : KeyState;
}

public sealed class KeyRing
{
    private readonly ISafe safe;
    private readonly Prefs prefs;
    private readonly KeyCheck check;
    private readonly HttpClient http;
    private readonly Dictionary<Service, KeyState> state = [];
    private readonly Dictionary<Service, string> waiting = [];
    private readonly Dictionary<Service, Company> shelf = [];
    private readonly Dictionary<Service, DateTime> stocked = [];

    public event Action? Changed;
    public event Action? Chose;
    public (Service From, string Words)? Moved { get; private set; }

    public KeyRing(ISafe safe, Prefs prefs, HttpMessageHandler? through = null)
    {
        (this.safe, this.prefs, check) = (safe, prefs, new KeyCheck(through));
        http = new HttpClient(through ?? new SocketsHttpHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(15) };
        Again();
    }

    public void Again()
    {
        foreach (var s in Service.All) state[s] = s == Service.ChatGPT ? Plan is { } plan ? new KeyState.Works(plan.Email) : new KeyState.None() : !s.TakesKey ? HearsHere ? new KeyState.Works("") : new KeyState.None() : s == Service.Own ? OwnReady ? new KeyState.Works(OwnAddress) : new KeyState.None() : safe.Read(s.Id) is { Length: > 0 } key ? new KeyState.Works(Service.Hint(key)) : new KeyState.None();
        if (!Works(Mind) && safe is not Vault { On: true, IsOpen: false } && Service.Minds.FirstOrDefault(Works) is { } other) Mind = other;
    }

    public Service Mind { get => Service.Of(prefs.Text("mind")) is { Thinks: true } s ? s : Service.Claude; private set => prefs.Set("mind", value.Id); }
    public Service Speech { get => Service.Of(prefs.Text("speech")) is { Speaks: true } s ? s : Service.Speakers.FirstOrDefault(Works) ?? Service.Deepgram; private set => prefs.Set("speech", value.Id); }
    public string OwnAddress => prefs.Text("ownAddress");
    private bool OwnReady => Service.SafeAddress(OwnAddress) is not null && Pick(Service.Own).Length > 0;
    public string Pick(Service s) => prefs.Text("model." + s.Id);
    public (Service Service, string Model)? Work => Service.Of(prefs.Text("workMind")) is { } s && Works(s) ? (s, prefs.Text("workModel")) : null;

    public bool HearsHere { get; set { field = value; state[Service.ThisPC] = value ? new KeyState.Works("") : new KeyState.None(); } }
    public KeyState State(Service s) => state[s];
    public string Key(Service s) => s == Service.ChatGPT ? Plan?.Access ?? "" : s.TakesKey ? safe.Read(s.Id) : "";
    private (string? Instead, ChatGPTPlan Plan)? unsaved;
    public ChatGPTPlan? Plan => ChatGPTPlan.Of(safe.Read("chatgpt")) is not { } kept ? unsaved?.Plan : unsaved is { } u && (u.Instead ?? kept.Refresh) == kept.Refresh ? u.Plan : kept;

    public void SavePlan()
    {
        if (unsaved is not { } u) return;
        var kept = ChatGPTPlan.Of(safe.Read("chatgpt"))?.Refresh;
        if (kept is not null && u.Instead is not null && kept != u.Instead || safe.Write("chatgpt", u.Plan.Kept())) unsaved = null;
    }

    public bool TakePlan(ChatGPTPlan plan, bool renewed = false)
    {
        var was = ChatGPTPlan.Of(safe.Read("chatgpt"))?.Refresh;
        if (safe.Write("chatgpt", plan.Kept())) unsaved = null;
        else if (renewed) unsaved = (was ?? unsaved?.Instead, plan);
        else return false;
        shelf.Remove(Service.ChatGPT);
        if (!Works(Mind)) Mind = Service.ChatGPT;
        Be(Service.ChatGPT, new KeyState.Works(plan.Email));
        return true;
    }

    public void SignedIn() => Chose?.Invoke();
    public void SignedOut() => Be(Service.ChatGPT, new KeyState.Problem("ChatGPT signed Eevee out. Sign in again.", false));

    public bool Works(Service s) => state[s] is KeyState.Works;
    public bool Enough => Works(Mind) && Works(Speech);
    public bool CanWrite => Works(Mind);
    public IReadOnlyList<Company> Companies => [.. Service.Minds.Where(Works).Select(s => shelf.GetValueOrDefault(s) ?? new Company(s, []))];

    private void Be(Service s, KeyState now) { state[s] = now; Changed?.Invoke(); }
    public void Keep(Service s) { if (!s.TakesKey) return; waiting.Remove(s); var key = safe.Read(s.Id); Be(s, s == Service.Own && OwnReady ? new KeyState.Works(OwnAddress) : key.Length > 0 ? new KeyState.Works(Service.Hint(key)) : new KeyState.None()); }

    public void Use(Service s)
    {
        if (!Works(s)) return;
        if (s.Thinks && s != Mind) Mind = s; else if (s.Speaks && s != Speech) Speech = s; else return;
        Changed?.Invoke();
        Chose?.Invoke();
    }

    public async Task Take(string given, Service meant)
    {
        if (!meant.TakesKey) return;
        var key = given.Trim();
        var whose = meant == Service.OpenCode && Service.Whose(key) == Service.OpenAI ? meant : Service.Whose(key) ?? meant;
        if (Service.Mistake(key, whose) is { } wrong) { Be(meant, new KeyState.Problem(wrong, false)); return; }
        Moved = whose == meant ? null : (meant, $"That was your {whose.Name} key, so it went there.");
        if (whose != meant) Keep(meant);
        waiting[whose] = key;
        await Again(whose);
    }

    public async Task Again(Service s)
    {
        if (!waiting.TryGetValue(s, out var key)) return;
        Be(s, new KeyState.Checking());
        var found = await check.Check(s, key);
        if (!waiting.TryGetValue(s, out var still) || still != key) return;
        if (KeyCheck.Words(found, s) is { } why) { Be(s, new KeyState.Problem(why, found == Checked.NoCredit)); return; }
        if (!safe.Write(s.Id, key)) { Be(s, new KeyState.Problem("Windows didn’t keep the key. Try again.", false)); return; }
        waiting.Remove(s);
        shelf.Remove(s);
        if (s.Thinks && !Works(Mind)) Mind = s;
        if (s.Speaks && !Works(Speech)) Speech = s;
        Be(s, new KeyState.Works(Service.Hint(key)));
        Chose?.Invoke();
    }

    public async Task SetOwn(string address, string key)
    {
        if (Service.SafeAddress(address) is not { } url) { Be(Service.Own, new KeyState.Problem("Use a full address: https://, or http:// for something on this PC or your own network.", false)); return; }
        Be(Service.Own, new KeyState.Checking());
        try
        {
            var there = await List(Service.Own, key.Trim(), url.AbsoluteUri);
            if (there.Count == 0) { Be(Service.Own, new KeyState.Problem("It answered, but has no models yet. Add one there first.", false)); return; }
            if (!safe.Write(Service.Own.Id, key.Trim())) { Be(Service.Own, new KeyState.Problem("Windows didn’t keep the key. Try again.", false)); return; }
            prefs.Set("ownAddress", url.AbsoluteUri);
            if (there.All(m => m.Id != Pick(Service.Own))) prefs.Set("model.own", there[0].Id);
            if (!Works(Mind)) Mind = Service.Own;
            Be(Service.Own, new KeyState.Works(OwnAddress));
            Chose?.Invoke();
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { Be(Service.Own, new KeyState.Problem($"Nothing answered at {url.Host}. Is it running, and does the address end in /v1?", false)); }
    }

    public void Forget(Service s)
    {
        if (s == Service.ThisPC) return;
        safe.Write(s.Id, "");
        if (s == Service.ChatGPT) unsaved = null;
        waiting.Remove(s);
        shelf.Remove(s);
        if (s == Service.Own) { prefs.Set("ownAddress", null); prefs.Set("model.own", null); }
        if (prefs.Text("workMind") == s.Id) { prefs.Set("workMind", null); prefs.Set("workModel", null); }
        state[s] = new KeyState.None();
        if (s == Mind && Service.Minds.FirstOrDefault(Works) is { } next) Mind = next;
        if (s == Speech && Service.Speakers.FirstOrDefault(Works) is { } voice) Speech = voice;
        Changed?.Invoke();
        Chose?.Invoke();
    }

    public void Refused(Service s) { if (s.TakesKey) Be(s, new KeyState.Problem(KeyCheck.Words(Checked.Refused, s)!, false)); }

    public void Choose(Service s, string model)
    {
        if (!s.Thinks || !Works(s) || s == Service.Own && model.Length == 0) return;
        prefs.Set("model." + s.Id, model);
        Mind = s;
        Changed?.Invoke();
        Chose?.Invoke();
    }

    public void SetWork(Service? s, string model)
    {
        prefs.Set("workMind", s is not null && Works(s) ? s.Id : null);
        prefs.Set("workModel", s is not null && Works(s) ? model : null);
        Changed?.Invoke();
        Chose?.Invoke();
    }

    public bool Has(Service s, string model) => model.Length == 0 || shelf.TryGetValue(s, out var c) && c.Models.Any(m => m.Id == model);

    public async Task<string> Ask(Service s, string address)
    {
        using var ask = new HttpRequestMessage(HttpMethod.Get, address);
        KeyCheck.Sign(ask, s, Key(s));
        using var reply = await http.SendAsync(ask);
        reply.EnsureSuccessStatusCode();
        return await reply.Content.ReadAsStringAsync();
    }

    public async Task<IReadOnlyList<Model>> List(Service s, string key, string address = "")
    {
        var at = (s == Service.Own ? address : s.Address).TrimEnd('/') + "/models" + (s == Service.Claude ? "?limit=100" : "");
        using var ask = new HttpRequestMessage(HttpMethod.Get, at);
        KeyCheck.Sign(ask, s, key);
        using var reply = await http.SendAsync(ask);
        reply.EnsureSuccessStatusCode();
        return Model.Read(await reply.Content.ReadAsStringAsync());
    }

    public async Task Stock()
    {
        async Task One(Service s)
        {
            try { shelf[s] = new Company(s, await List(s, Key(s), OwnAddress)); stocked[s] = DateTime.UtcNow; }
            catch (Exception e) when (e is HttpRequestException or TaskCanceledException or InvalidOperationException) { if (!shelf.ContainsKey(s)) shelf[s] = new Company(s, [], true); }
        }
        await Task.WhenAll(Service.Minds.Where(Works).Where(s => shelf.GetValueOrDefault(s)?.Failed != false || stocked.GetValueOrDefault(s) < DateTime.UtcNow.AddMinutes(-15)).Select(One));
        Changed?.Invoke();
    }

    public JsonObject ForBrain()
    {
        var accounts = new JsonObject();
        foreach (var s in Service.Minds.Where(Works)) accounts[s.Id] = new JsonObject { ["key"] = Key(s), ["url"] = s == Service.Own ? OwnAddress : "" };
        return new JsonObject
        {
            ["anthropic_key"] = safe.Read(Service.Claude.Id), ["deepgram_key"] = safe.Read(Service.Deepgram.Id), ["eleven_key"] = safe.Read(Service.ElevenLabs.Id), ["speech"] = Speech.Id,
            ["mind"] = Mind.Id, ["mind_key"] = Mind == Service.Claude ? "" : Key(Mind), ["mind_url"] = Mind == Service.Own ? OwnAddress : "", ["mind_talk"] = Pick(Mind),
            ["accounts"] = accounts, ["work_mind"] = Work?.Service.Id ?? "", ["work_model"] = Work?.Model ?? "",
        };
    }
}
