using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;

namespace Eevee;

public static class Sealing
{
    private static readonly byte[] With = "eevee keys 1"u8.ToArray();

    public static string Seal(IReadOnlyDictionary<string, string> values, string key)
    {
        var inside = new JsonObject();
        foreach (var (k, v) in values) inside[k] = v;
        var (nonce, open) = (RandomNumberGenerator.GetBytes(12), Encoding.UTF8.GetBytes(inside.ToJsonString()));
        var (shut, tag) = (new byte[open.Length], new byte[16]);
        using var box = new AesGcm(Proof.Bytes(key) is { Length: 32 } k32 ? k32 : throw new VaultTrouble("The lock on your keys is broken."), 16);
        box.Encrypt(nonce, open, shut, tag, With);
        return Proof.Web([.. nonce, .. shut, .. tag]);
    }

    public static Dictionary<string, string>? Open(string given, string key)
    {
        if (Proof.Bytes(key) is not { Length: 32 } k || Proof.Bytes(given) is not { Length: > 28 } all) return null;
        var open = new byte[all.Length - 28];
        try { using var box = new AesGcm(k, 16); box.Decrypt(all[..12], all[12..^16], all[^16..], open, With); } catch (CryptographicException) { return null; }
        return Json.Read(Encoding.UTF8.GetString(open))?.Where(p => p.Value is JsonValue).ToDictionary(p => p.Key, p => p.Value!.ToString());
    }
}

public sealed class VaultTrouble(string why, bool away = false, bool changed = false) : Exception(why)
{
    public bool Away => away;
    public bool Changed => changed;
}

public enum VaultState { Still, Busy, Old, Others, Failed }

public sealed class Vault : ISafe, IDisposable
{
    private sealed class Locked() : Exception("This PC can’t open the keys on your Cloudflare.");
    private const int Needs = 4;
    private static readonly string[] Boxes = ["ai", "mac"];
    private static readonly Dictionary<string, string> Box = new()
    {
        ["claude"] = "ai", ["deepgram"] = "ai", ["elevenlabs"] = "ai", ["openrouter"] = "ai", ["openai"] = "ai", ["gemini"] = "ai", ["nvidia"] = "ai", ["groq"] = "ai", ["opencode"] = "ai", ["own"] = "ai",
        ["spotify"] = "mac", ["mail"] = "mac", ["plugs"] = "mac", ["browserbase"] = "mac", ["chatgpt"] = "mac", ["google"] = "mac",
    };

    private readonly ISafe device;
    private readonly Prefs prefs;
    private readonly Func<Relay?> relay;
    private readonly HttpClient http;
    private readonly Lock gate = new();
    private readonly Dictionary<string, int> turns = [];
    private Dictionary<string, string> values = [];
    private Task saving = Task.CompletedTask;
    private bool again;

    public bool On { get; private set; }
    public bool IsOpen { get; private set; }
    public VaultState State { get; private set; }
    public string Why { get; private set; } = "";
    public TimeSpan Retry { get; set; } = TimeSpan.FromSeconds(10);
    public event Action? Changed;
    public event Action? Moved;

    public Vault(ISafe device, Prefs prefs, Func<Relay?> relay, HttpMessageHandler? by = null)
    {
        (this.device, this.prefs, this.relay, On) = (device, prefs, relay, prefs.Yes("keysInCloud"));
        http = new HttpClient(by ?? new SocketsHttpHandler { AllowAutoRedirect = false }, by is null) { Timeout = TimeSpan.FromSeconds(20) };
    }

    private static string Outside(string name) => name == "claude" ? "anthropic" : name;
    private static string Inside(string name) => name == "anthropic" ? "claude" : name;

    public bool HasRelay => relay() is not null;
    public string LockForPhones => On ? Locks().GetValueOrDefault("ai", "") : "";

    public string Read(string name)
    {
        if (!Box.ContainsKey(name)) return device.Read(name);
        lock (gate) if (On) return values.GetValueOrDefault(name, "");
        return device.Read(name);
    }

    public bool Write(string name, string value)
    {
        if (!Box.ContainsKey(name) || !On) return device.Write(name, value);
        if (!device.Write(name, value)) return false;
        lock (gate)
        {
            if (value.Length == 0) values.Remove(name); else values[name] = value;
            var gone = Gone();
            if (value.Length == 0) gone.Add(name); else gone.Remove(name);
            KeepGone(gone);
        }
        if (IsOpen) Save();
        return true;
    }

    private HashSet<string> Gone() => [.. prefs.Text("keysGone").Split(',', StringSplitOptions.RemoveEmptyEntries)];
    private void KeepGone(HashSet<string> gone) => prefs.Set("keysGone", string.Join(',', gone.Order(StringComparer.Ordinal)));
    private Dictionary<string, string> Locks() => Json.Read(device.Read("vault"))?.Where(p => p.Value is JsonValue).ToDictionary(p => p.Key, p => p.Value!.ToString()) ?? [];

    private Dictionary<string, string> MadeLocks()
    {
        var have = Locks();
        foreach (var box in Boxes) if (Proof.Bytes(have.GetValueOrDefault(box, ""))?.Length != 32) have[box] = Proof.Random(32);
        var all = new JsonObject();
        foreach (var (k, v) in have) all[k] = v;
        return device.Write("vault", all.ToJsonString()) ? have : throw new VaultTrouble("Windows didn’t keep the lock. Try again.");
    }

    private void Be(VaultState state, string why = "") { (State, Why) = (state, why); Changed?.Invoke(); }

    private async Task<(int Status, JsonObject Said)> Ask(HttpMethod how, string path, JsonObject? body = null)
    {
        if (relay() is not { } at || !at.Url.StartsWith("https://", StringComparison.Ordinal)) throw new VaultTrouble("Connect your Cloudflare first, under Phone.");
        using var ask = new HttpRequestMessage(how, $"{at.Url}/keys/{path}") { Headers = { { "Authorization", "Bearer " + at.Mac }, { "Cache-Control", "no-store" } } };
        if (body is not null) ask.Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json");
        try { using var said = await http.SendAsync(ask); return ((int)said.StatusCode, Json.Read(await said.Content.ReadAsStringAsync()) ?? []); }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException or IOException) { throw new VaultTrouble("Your keys are on your Cloudflare, and it couldn’t be reached. Check your connection.", true); }
    }

    public async Task<int?> Version()
    {
        if (relay() is not { } at) return null;
        try { return Json.Read(await http.GetStringAsync(at.Url + "/health"))?.Whole("version"); } catch (Exception e) when (e is HttpRequestException or OperationCanceledException or IOException) { return null; }
    }

    private async Task<Dictionary<string, string>?> Fetch(string box, Dictionary<string, string> locks)
    {
        var (status, said) = await Ask(HttpMethod.Get, box);
        if (status == (int)HttpStatusCode.NotFound) { turns[box] = 0; return null; }
        if (status != 200 || said.Text("sealed").Length == 0 || said.Whole("turn") is not { } turn) throw new VaultTrouble(status == 401 ? "Your Cloudflare didn’t accept this PC. Connect it again under Phone." : "Your Cloudflare couldn’t give the keys. Try again in a moment.", status != 401);
        turns[box] = turn;
        var inside = Sealing.Open(said.Text("sealed"), locks.GetValueOrDefault(box, "")) ?? throw new Locked();
        return inside.Select(p => (Name: Inside(p.Key), p.Value)).Where(p => Box.GetValueOrDefault(p.Name) == box).ToDictionary(p => p.Name, p => p.Value);
    }

    private async Task Put(string box, Dictionary<string, string> all, Dictionary<string, string> locks)
    {
        var inside = all.Where(p => Box.GetValueOrDefault(p.Key) == box && p.Value.Length > 0).ToDictionary(p => Outside(p.Key), p => p.Value);
        var (status, said) = await Ask(HttpMethod.Put, box, new JsonObject { ["sealed"] = Sealing.Seal(inside, locks.GetValueOrDefault(box, "")), ["was"] = turns.GetValueOrDefault(box) });
        if (status == (int)HttpStatusCode.Conflict) throw new VaultTrouble("The keys were changed somewhere else.", false, true);
        if (status != 200 || said.Whole("turn") is not { } turn) throw new VaultTrouble("Your Cloudflare couldn’t save the keys. Try again in a moment.");
        turns[box] = turn;
    }

    private Dictionary<string, string> Waiting()
    {
        var (gone, all) = (Gone(), new Dictionary<string, string>());
        foreach (var name in Box.Keys) if (device.Read(name) is { Length: > 0 } kept) all[name] = kept; else if (gone.Contains(name)) all[name] = "";
        return all;
    }

    private static Dictionary<string, string> Mixed(Dictionary<string, string> a, Dictionary<string, string> over) { var all = new Dictionary<string, string>(a); foreach (var (k, v) in over) all[k] = v; return all; }
    private static Dictionary<string, string> Full(IEnumerable<KeyValuePair<string, string>> all) => all.Where(p => p.Value.Length > 0).ToDictionary();

    public async Task Open()
    {
        var (locks, all) = (Locks(), new Dictionary<string, string>());
        try
        {
            foreach (var box in Boxes) all = Mixed(all, await Fetch(box, locks) ?? throw new VaultTrouble("Your keys aren’t on your Cloudflare any more. It may have been set up again, or on another account."));
        }
        catch (Exception e) when (e is VaultTrouble or Locked) { Be(VaultState.Failed, e.Message); throw e as VaultTrouble ?? new VaultTrouble(e.Message); }
        var more = Waiting();
        lock (gate) values = Full(Mixed(all, more));
        IsOpen = true;
        Be(VaultState.Still);
        if (more.Count > 0) Save();
    }

    public Task AsWished() => !On && State != VaultState.Busy && HasRelay && prefs.Yes("keysWanted") ? TurnOn() : Task.CompletedTask;

    public async Task TurnOn(bool replacing = false)
    {
        if (On || State == VaultState.Busy) return;
        prefs.Set("keysWanted", true);
        Be(VaultState.Busy);
        try
        {
            if ((await Version() ?? throw new VaultTrouble("Your Cloudflare couldn’t be reached. Check your connection.", true)) < Needs) { Be(VaultState.Old, "Your Cloudflare needs an update first. Connect it again under Phone."); return; }
            var locks = MadeLocks();
            var sent = Full(Waiting());
            var mine = new Dictionary<string, string>(sent);
            foreach (var box in Boxes)
                try { mine = Mixed(await Fetch(box, locks) ?? [], mine); } catch (Locked) { if (!replacing) { Be(VaultState.Others, "There are keys on your Cloudflare that this PC can’t open. Replacing them deletes them."); return; } }
            foreach (var box in Boxes)
            {
                await Put(box, mine, locks);
                var back = await Fetch(box, locks) ?? [];
                if (!back.OrderBy(p => p.Key).SequenceEqual(mine.Where(p => Box[p.Key] == box).OrderBy(p => p.Key))) throw new VaultTrouble("Your Cloudflare gave something else back, so your keys stay on this PC.");
            }
            var now = Waiting();
            lock (gate)
            {
                values = Full(Mixed(mine.Where(p => !sent.ContainsKey(p.Key) || now.ContainsKey(p.Key)).ToDictionary(), now));
                prefs.Set("keysInCloud", true);
                (On, IsOpen) = (true, true);
                KeepGone([.. sent.Keys.Where(k => !now.ContainsKey(k))]);
            }
            foreach (var (k, v) in mine) if (device.Read(k) == v) device.Write(k, "");
            Be(VaultState.Still);
            if (Waiting().Count > 0) Save();
            Moved?.Invoke();
        }
        catch (Exception e) when (e is VaultTrouble or Locked) { Be(VaultState.Failed, e.Message); }
    }

    public async Task TurnOff()
    {
        if (!On || State == VaultState.Busy) return;
        Be(VaultState.Busy);
        try
        {
            if (!IsOpen) { await Open(); Be(VaultState.Busy); }
            await saving.WaitAsync(TimeSpan.FromSeconds(30)).ContinueWith(_ => { }, TaskScheduler.Default);
            lock (gate)
            {
                foreach (var (k, v) in values) if (!device.Write(k, v) || device.Read(k) != v) throw new VaultTrouble("Windows didn’t keep every key. Try again.");
                Leave();
            }
            prefs.Set("keysWanted", false);
            try { await Ask(HttpMethod.Delete, ""); } catch (VaultTrouble) { }
            Moved?.Invoke();
        }
        catch (Exception e) when (e is VaultTrouble or Locked) { Be(VaultState.Failed, e.Message); }
    }

    private void Leave()
    {
        lock (gate)
        {
            prefs.Set("keysInCloud", false);
            (On, IsOpen, values) = (false, false, []);
            KeepGone([]);
        }
        turns.Clear();
        Be(VaultState.Still);
    }

    public void StartAgain() { Leave(); prefs.Set("keysWanted", false); Moved?.Invoke(); }

    public async Task RelayChanged()
    {
        for (var i = 0; i < 30 && !(await Version() >= Needs); i++) await Task.Delay(Retry / 5);
        if (!On) { await AsWished(); return; }
        if (!IsOpen) return;
        await saving;
        var locks = Locks();
        foreach (var box in Boxes) try { if (await Fetch(box, locks) is null) await Put(box, new(values), locks); } catch (Exception e) when (e is VaultTrouble or Locked) { }
        Save();
    }

    private void Save()
    {
        lock (gate) { if (!saving.IsCompleted) { again = true; return; } saving = Saves(); }
    }

    public Task Saved() => saving;

    private async Task Saves()
    {
        await Task.Yield();
        while (On)
        {
            Dictionary<string, string> all, more;
            lock (gate) { again = false; all = new(values); more = Waiting(); }
            try
            {
                var locks = Locks();
                foreach (var box in more.Keys.Select(k => Box[k]).Distinct().ToList())
                    try { await Put(box, all, locks); }
                    catch (VaultTrouble e) when (e.Changed)
                    {
                        var there = await Fetch(box, locks) ?? all.Where(p => Box[p.Key] == box).ToDictionary();
                        var mixed = Mixed(there, more.Where(p => Box[p.Key] == box).ToDictionary());
                        await Put(box, mixed, locks);
                        lock (gate) values = Full(Mixed(Mixed(values.Where(p => Box[p.Key] != box).ToDictionary(), mixed), Waiting()));
                    }
                lock (gate)
                {
                    if (!On) return;
                    var gone = Gone();
                    foreach (var (k, v) in more) if (device.Read(k) == v) { if (v.Length == 0) gone.Remove(k); else device.Write(k, ""); }
                    KeepGone(gone);
                    if (!again) return;
                }
            }
            catch (Exception e) when (e is VaultTrouble or Locked) { await Task.Delay(Retry); }
        }
    }

    public void Dispose() => http.Dispose();
}
