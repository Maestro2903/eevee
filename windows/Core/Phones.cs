using System.Security.Cryptography;
using System.Text.Json.Nodes;

namespace Eevee;

public sealed record Phone(string Id, string Name, bool On, bool Android, bool Shell, bool Files, bool Keys, bool Google, bool Chats, bool Logins, bool Open)
{
    public bool Has(string what) => what switch { "shell" => Shell, "files" => Files, "keys" => Keys, "google" => Google, "chats" => Chats, "logins" => Logins, _ => false };
}

public sealed record Phones(bool Ready, bool Connected, bool Agents, Service Mind, string Problem, IReadOnlyList<Phone> Items, IReadOnlyList<string> Leaving)
{
    public static readonly Phones None = new(false, false, false, Service.Claude, "", [], []);

    public static Phones Of(JsonObject e) => new(e.Yes("ready"), e.Yes("connected"), e.Yes("agents"), Service.Of(e.Text("mind")) ?? Service.Claude, e.Text("problem"),
        [.. e.Objects("items").Where(p => p.Text("id").Length > 0 && p.Text("name").Length > 0).Select(p => new Phone(p.Text("id"), p.Text("name"), p.Yes("on"), p.Text("kind") == "android", p.Yes("shell"), p.Yes("files"), p.Yes("keys"), p.Yes("google"), p.Yes("chats"), p.Yes("logins"), p.Yes("open")))],
        [.. e.Objects("leaving").Select(l =>
        {
            var what = (l["what"] as JsonArray ?? []).Select(w => w?.ToString() switch { "jobs" => "cloud agents", "google" => "Google", "keys" => "your keys", _ => null }).OfType<string>();
            return $"{(l.Text("name") is { Length: > 0 } n ? n : "A phone")} can still use {string.Join(" and ", what)} until your Cloudflare answers. Eevee keeps trying.";
        })]);
}

public abstract record RelayState
{
    public sealed record Idle : RelayState;
    public sealed record Setting(RelayStep Step) : RelayState;
    public sealed record Choosing(IReadOnlyList<CloudAccount> Accounts) : RelayState;
    public sealed record Failed(string Why) : RelayState;
    public sealed record Ready : RelayState;
    public sealed record Taken(CloudAccount? On) : RelayState;
}

public sealed partial class Assistant
{
    private ISafe? safe;
    private Func<string, RelaySetup>? relays;
    private Func<string, Task<bool>> sure = _ => Task.FromResult(false);
    private string token = "";

    public Phones Phones { get; private set; } = Phones.None;
    public string PhoneCode { get; private set; } = "";
    public RelayState Relay { get; private set; } = new RelayState.Idle();
    public bool KeepsToken { get; private set; }
    public bool HasToken => token.Length > 0;
    public bool AgentsBusy { get; private set; }
    public string? AgentsProblem { get; private set; }

    private Vault? vault;
    public Vault? Vault => vault;
    public bool KeysAway { get; private set; }

    public void Use(Vault vault)
    {
        this.vault = vault;
        vault.Changed += () => main(() => Say(Part.Model));
        vault.Moved += () => main(() => { ReadAgain(); if (line is not null) Ended(); _ = Launch(true); });
    }

    private void ReadAgain() { Ring.Again(); Browses?.Again(); Google = GoogleAccess.Of(safe?.Read("google") ?? ""); }

    private async Task<bool> OpenVault(int mine)
    {
        if (!KeysAway && Setup != Setup.Failed) { Setup = Setup.Starting; Say(Part.Setup); }
        try { await vault!.Open(); if (mine == launches) ReadAgain(); return mine == launches; }
        catch (VaultTrouble e)
        {
            if (mine != launches) return false;
            if (!e.Away) (Setup, Why) = (Setup.Failed, e.Message);
            else if (!KeysAway || Setup != Setup.Ready) try { await brain.Start(new JsonObject { ["away"] = true }); if (mine != launches) return false; (KeysAway, Setup) = (true, Setup.Ready); brain.Send("skills"); } catch (Exception) when (mine == launches) { (Setup, Why) = (Setup.Failed, e.Message); }
            later(TimeSpan.FromSeconds(15), () => { if (mine == launches) _ = Launch(true); });
            Say(Part.All);
            return false;
        }
    }

    private bool NoKeys() { if (KeysAway) Report("Your keys are on your Cloudflare, which can’t be reached right now."); return KeysAway; }

    public void Use(ISafe safe, Func<string, RelaySetup> relays, Func<string, Task<bool>> sure)
    {
        (this.safe, this.relays, this.sure) = (safe, relays, sure);
        token = safe.Read("cloudflare");
        KeepsToken = HasToken;
        Answer("chat_lock_wanted", _ => Task.FromResult(new JsonObject { ["lock"] = Lock("chats", "", true) }));
        Answer("login_lock_wanted", e => Task.FromResult(new JsonObject { ["lock"] = Lock("logins", e.Text("lock"), false) }));
    }

    private static bool IsLock(string text)
    {
        try { return Convert.FromBase64String(text.Replace('-', '+').Replace('_', '/').PadRight((text.Length + 3) / 4 * 4, '=')).Length == 32; } catch (FormatException) { return false; }
    }

    private static string FreshLock() => Convert.ToBase64String(RandomNumberGenerator.GetBytes(32)).TrimEnd('=').Replace('+', '-').Replace('/', '_');

    private string Lock(string name, string given, bool anew)
    {
        if (safe is null) return "";
        var now = anew ? FreshLock() : given.Length > 0 ? given : safe.Read(name) is { Length: > 0 } had ? had : "";
        return IsLock(now) && safe.Write(name, now) ? now : "";
    }

    private void AddPhoneKeys(JsonObject config)
    {
        if (safe is null) return;
        config["phones"] = safe.Read("phones");
        config["vault_key"] = vault?.LockForPhones ?? "";
        var chats = safe.Read("chats");
        if (!IsLock(chats)) chats = Lock("chats", "", true);
        var logins = safe.Read("logins");
        if (!IsLock(logins)) logins = Lock("logins", FreshLock(), false);
        (config["chat_lock"], config["login_lock"]) = (chats, logins);
    }

    public void AskPhones() => brain.Send("phones");
    public async Task AddPhone()
    {
        if (await sure("Add a phone that can use your keys, chats and accounts, also while this PC is off")) brain.Send("phone_pair", new JsonObject { ["alone"] = true });
    }

    public void DropCode() { if (PhoneCode.Length == 0) return; PhoneCode = ""; brain.Send("phone_pair_end"); Say(Part.Phones); }
    public void RemovePhone(Phone phone) => brain.Send("phone_remove", new JsonObject { ["id"] = phone.Id });

    public async Task Give(Phone phone, string what, bool on)
    {
        var why = what switch
        {
            "shell" => $"Let {phone.Name} run commands on this PC",
            "keys" => $"Copy your AI and voice keys to {phone.Name}",
            "google" => $"Let {phone.Name} use your Gmail and calendar",
            "chats" => $"Keep your chats locked on your Cloudflare, for {phone.Name} too",
            "logins" => $"Let {phone.Name} use your accounts: {string.Join(", ", Lent.Append("routines"))}",
            _ => $"Let {phone.Name} see the files on this PC",
        };
        if (on && what is "chats" or "logins" && on && vault is not null && await vault.Version() is var there && !(there >= (what == "logins" ? 7 : 5)))
        {
            Report(there is null ? "Your Cloudflare couldn’t be reached. Check your connection." : "Your relay needs an update first.");
            RelayIsOld = there is not null;
            Say(Part.Phones);
            return;
        }
        if (on && !await sure(why)) { Say(Part.Phones); return; }
        brain.Send("phone_give", new JsonObject { ["id"] = phone.Id, ["what"] = what, ["on"] = on });
    }

    private bool FromPhones(JsonObject e)
    {
        switch (e.Text("type"))
        {
            case "phones":
                if (e.Has("saved")) { safe?.Write("phones", e.Text("saved") is "[]" ? "" : e.Text("saved")); PhoneCode = ""; }
                var before = Phones;
                Phones = Phones.Of(e);
                if (Phones.Items.Any(p => p.Logins) && !before.Items.Any(p => p.Logins)) SendSpot();
                if (Phones.Items.FirstOrDefault(p => p.Open && !before.Items.Any(b => b.Id == p.Id && b.Open)) is { } opened) Mention($"{opened.Name} opened a terminal on this PC.");
                break;
            case "phone_code": PhoneCode = e.Text("code"); break;
            default: return false;
        }
        Say(Part.Phones);
        return true;
    }

    public void TakeToken(string given)
    {
        var key = given.Trim();
        if (Service.Mistake(key, Service.Cloudflare) is { } wrong) { Relay = new RelayState.Failed(wrong); Say(Part.Phones); return; }
        token = key;
        _ = SetUp(null);
    }

    public void Choose(CloudAccount account) => _ = SetUp(account);
    public void ForgetToken() { token = ""; safe?.Write("cloudflare", ""); KeepsToken = false; if (Relay is not RelayState.Setting) Relay = new RelayState.Idle(); Say(Part.Phones); }

    public async Task Renew(bool evenIfAnothers = false)
    {
        if (!HasToken || Relay is RelayState.Setting || relays is null) return;
        var (before, mine) = (token, evenIfAnothers ? true : await relays(token).IsMine());
        if (token != before || Relay is RelayState.Setting) return;
        if (mine == true) { await SetUp(null); return; }
        Relay = new RelayState.Failed(mine == false ? "Another computer set this relay up again. Updating it from here would cut that one off." : "Your relay couldn’t be reached. Check your connection, then try again.");
        Say(Part.Phones);
    }

    public IReadOnlyList<string> Lent => [.. (string[])(HasSpotify ? ["Spotify"] : []), .. (string[])(Browses?.HasKey == true ? ["Browserbase"] : []), .. plugs.Where(p => p.On && p.Url.StartsWith("https://", StringComparison.Ordinal)).Select(p => p.Name)];
    public bool RelayIsOld { get; private set; }
    public void TakeOver(CloudAccount? on) { vault?.MayReplace(); _ = SetUp(on, true); }

    private void KeepRelayNew(int mine, double after = 30) => later(TimeSpan.FromSeconds(after), async () =>
    {
        if (mine != launches || vault is null || !vault.HasRelay || !Phones.Ready && Setup != Setup.Ready) return;
        var there = await vault.Version();
        if (mine != launches) return;
        RelayIsOld = there < RelaySetup.Version;
        if (!RelayIsOld) { if (there is null) KeepRelayNew(mine, 1800); return; }
        Say(Part.Phones);
        var idle = line is null && Phase == Phase.Asleep && !Phones.Items.Any(p => p.On) && !cards.Values.Any(c => c.Waits || c.Kind == "task" && c.Data.Text("status") == "working");
        if (idle && KeepsToken) await Renew();
        if (mine == launches) KeepRelayNew(mine, idle ? 7200 : 300);
    });

    private async Task SetUp(CloudAccount? account, bool take = false)
    {
        if (relays is null || Relay is RelayState.Setting || !HasToken) return;
        var (key, its) = (token, relays(token));
        var had = its.Kept;
        void At(RelayStep step) { Relay = new RelayState.Setting(step); Say(Part.Phones); }
        At(RelayStep.Account);
        try
        {
            await its.Run(account, At, take);
            if (token == key) KeepsToken = safe?.Write("cloudflare", key) == true;
            (Relay, RelayIsOld) = (new RelayState.Ready(), false);
            Say(Part.Phones);
            if (vault is not null) _ = vault.RelayChanged();
            var now = its.Kept;
            if (had is null || now is null || had.Url != now.Url || had.Key != now.Key || had.Mac != now.Mac || !Phones.Ready) await Renewed();
        }
        catch (RelayFailure e)
        {
            Relay = e.Taken ? new RelayState.Taken(account) : e.Several.Count > 0 ? new RelayState.Choosing(e.Several) : new RelayState.Failed(e.Message);
            if ((e.Refused || e.Lacks) && token == key)
            {
                var kept = safe?.Read("cloudflare") ?? "";
                if (key != kept) token = kept; else if (e.Refused && await its.IsDead() && token == key) { token = ""; safe?.Write("cloudflare", ""); KeepsToken = false; }
            }
            Say(Part.Phones);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Relay = new RelayState.Failed("It couldn’t be kept on this PC. " + e.Message); Say(Part.Phones); }
    }

    private async Task Renewed()
    {
        if (line is not null) Ended();
        await Launch(true);
    }

    public IReadOnlyList<Service> AgentMinds => [.. Service.Minds.Where(s => s.Id is "claude" or "openrouter" or "openai" or "gemini" or "groq").Where(Ring.Works)];

    public async Task CloudAgents(Service? mind)
    {
        if (relays is null || !HasToken || AgentsBusy) return;
        (AgentsBusy, AgentsProblem) = (true, null);
        Say(Part.Phones);
        var old = relays(token).Kept;
        try
        {
            var lead = mind is not null && Ring.Work is { } w && w.Service == mind ? w.Model : "";
            await relays(token).Agents(mind?.Id, mind is null ? "" : Ring.Key(mind), lead);
            await Launch(true);
        }
        catch (RelayFailure e) { AgentsProblem = e.Message; if (relays(token).Kept is { } now && (now.Agents, now.Mind) != (old?.Agents, old?.Mind)) await Launch(true); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { AgentsProblem = e.Message; }
        AgentsBusy = false;
        Say(Part.Phones);
    }
}
