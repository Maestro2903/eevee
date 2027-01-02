using System.Text.Json.Nodes;

namespace Eevee;

public enum Setup { Starting, NeedsKeys, Ready, Failed }

public abstract record Place
{
    public sealed record Chat : Place;
    public sealed record Past(int Id) : Place;
    public sealed record Settings : Place;
    public sealed record Mail : Place;
    public sealed record Music : Place;
    public sealed record Routines : Place;
    public sealed record Files(string At = "") : Place;
}

[Flags]
public enum Part { None = 0, Setup = 1, Place = 2, Chat = 4, Cards = 8, Phase = 16, Talks = 32, Model = 64, Notice = 128, Memory = 256, Spending = 512, Found = 1024, Given = 2048, Voice = 4096, Phones = 8192, Mail = 16384, Music = 32768, Routines = 65536, Google = 131072, Ringers = 262144, Tools = 524288, Extras = 1048576, All = 2097151 }

public sealed record Fact(int Id, string Text);

public sealed partial class Assistant
{
    private readonly IBrain brain;
    private readonly Prefs prefs;
    private readonly Action<TimeSpan, Action> later;
    private readonly Action<Action> main;
    private readonly Dictionary<string, Card> cards = [];
    private readonly Dictionary<string, Func<JsonObject, Task<JsonObject>>> answers = [];
    private List<Moment> moments = [];
    private int count;
    private int? mine, hers;
    private string before = "";
    private bool writing, launching, unheard;
    private int restarts, launches;
    private int? asksOlder;
    private (int Id, int Turns, int Mark)? joining;

    public event Action<Part>? Changed;
    public event Action<string>? Opens;
    public event Action<string>? Copies;
    public event Action<string>? OpensPart;
    public event Action<JsonObject>? Others;
    public event Action<string>? Composes;
    public void Compose(string text) { Composes?.Invoke(text); OpensPart?.Invoke("window"); }
    public void Signal(string type, JsonObject? data = null) => brain.Send(type, data);

    public Assistant(IBrain brain, KeyRing ring, Prefs prefs, Action<TimeSpan, Action> later, Action<Action>? main = null)
    {
        (this.brain, Ring, this.prefs, this.later, this.main) = (brain, ring, prefs, later, main ?? (act => act()));
        brain.Came += Handle;
        brain.Ended += () => { if (Setup == Setup.Ready) _ = Again(); };
        ring.Chose += () => _ = KeysChanged();
        ring.Changed += () => Say(Part.Model);
        Answer("models_wanted", async _ => { await ring.Stock(); return new JsonObject { ["companies"] = new JsonArray([.. ring.Companies.Select(c => (JsonNode)new JsonObject { ["id"] = c.Service.Id, ["name"] = c.Service.Name, ["failed"] = c.Failed, ["models"] = new JsonArray([.. c.Models.Select(m => (JsonNode)new JsonObject { ["id"] = m.Id, ["name"] = m.Name, ["about"] = m.About, ["room"] = m.Room ?? 0, ["weighs"] = m.Weighs })]) })]) }; });
        Answer("news_state", _ => Task.FromResult(new JsonObject { ["state"] = Talking || Overlaid ? "busy" : Quiet() }));
        Answer("show_here", e =>
        {
            if (e.Inside("card") is { } c && Card.Of(c) is { } card) { cards.TryAdd(card.Id, card); Present(card.Id, cards[card.Id].Kind, cards[card.Id].Data); OpensPart?.Invoke("window"); }
            else if (e.Text("path") is { Length: > 0 } path) { if (!File.Exists(path) && !Directory.Exists(path)) return Task.FromResult(new JsonObject { ["problem"] = "That isn’t on the PC any more." }); Opens?.Invoke(path); }
            else OpensPart?.Invoke(e.Text("part") is "chat_bubble" or "" ? "window" : e.Text("part"));
            return Task.FromResult(new JsonObject { ["shown"] = true, ["locked"] = Locked() });
        });
        Answer("close", _ => Task.FromResult(new JsonObject { ["closed"] = "", ["open"] = new JsonArray() }));
        foreach (var no in new[] { "timer", "calendar", "coming", "add_event", "add_reminder", "quit_app", "find_event", "change_event", "delete_events" }) Answer(no, _ => Task.FromResult(new JsonObject { ["error"] = NotYet }));
        foreach (var no in new[] { "capture", "hands_begin", "hands_see", "hands_do", "marks", "browse" }) Answer(no, _ => Task.FromResult(new JsonObject { ["problem"] = NotYet }));
        foreach (var no in new[] { "login_lock_wanted", "chat_lock_wanted" }) Answer(no, _ => Task.FromResult(new JsonObject { ["lock"] = "" }));
    }

    public Func<bool> Locked { get; set; } = () => false;
    public Func<string> Quiet { get; set; } = () => "free";
    private const string NotYet = "Eevee can’t do that on Windows yet.";

    public KeyRing Ring { get; }
    public Setup Setup { get; private set; } = Setup.Starting;
    public Exception? Fault { get; private set; }
    public string Why { get; private set; } = "";
    public Place Place { get; private set; } = new Place.Chat();
    public Phase Phase { get; private set; }
    public IReadOnlyList<Moment> Moments => moments;
    public IReadOnlyList<Moment> PastMoments { get; private set; } = [];
    public IReadOnlyDictionary<string, Card> Cards => cards;
    public IReadOnlyList<Talk> Talks { get; private set; } = [];
    public bool MoreTalks { get; private set; }
    public IReadOnlyList<(Talk Talk, string Text)> Found { get; private set; } = [];
    public string Query { get; private set; } = "";
    public int? CurrentTalk { get; private set; }
    public int Page { get; private set; }
    public string? Notice { get; private set; }
    public bool IsProblem { get; private set; }
    public IReadOnlyList<Fact> Facts { get; private set; } = [];
    public JsonObject? Spending { get; private set; }
    public IReadOnlyList<string> Giving { get; private set; } = [];
    public string? Correcting { get; private set; }
    public int? Used { get; private set; }
    private Chosen thinks = new();
    public Chosen Thinks => OnNewPage ? thinks.OnNewPage : thinks;
    public bool Writing => writing && Phase != Phase.Asleep;
    public bool OnNewPage => CurrentTalk is null && !moments.Any(m => m.What is What.Mine or What.Eevee);

    public void Answer(string kind, Func<JsonObject, Task<JsonObject>> with) => answers[kind] = with;
    private void Say(Part what) => Changed?.Invoke(what);
    public void OnMain(Action what) => main(what);
    public BrowsePlace? Browses { get; private set; }
    public void Use(BrowsePlace place) { Browses = place; place.Changed += () => { SendSpot(); Say(Part.Tools); }; }
    private async void SendSpot() { if (Browses is { } b && Setup == Setup.Ready) brain.Send("browses", await b.Lent(Phones.Items.Any(p => p.Logins))); }
    public Func<bool> Composing { get; set; } = () => false;
    public Func<bool> Busy { get; set; } = () => false;
    public bool Idle => line is null && !Busy() && Teaching.Length == 0 && renewing.IsCompleted && !writing && !Dictating && Reading is null && Using.Length == 0 && Phase == Phase.Asleep && !Composing() && Writes is null && !Ringers.Any(r => !r.Reminder || r.At < DateTimeOffset.UtcNow.AddMinutes(10)) && Relay is not RelayState.Setting
        && !Phones.Items.Any(p => p.On) && !Routines.Any(r => r.Running) && Backup is not BackupState.Busy && !cards.Values.Any(c => c.Waits || c.Kind is "task" or "web" && c.Data.Text("status") == "working");

    public Task Launch() => Launch(false);

    private async Task Launch(bool again)
    {
        var mine = ++launches;
        if (vault is { On: true, IsOpen: false } && !await OpenVault(mine)) return;
        if (mine != launches) return;
        Invites();
        if (!Ring.CanWrite) { Setup = Setup.NeedsKeys; brain.Stop(); Say(Part.Setup); return; }
        KeysAway = false;
        launching = true;
        if (!again) { Setup = Setup.Starting; Say(Part.Setup); }
        await RenewPlan();
        if (mine != launches) return;
        try
        {
            var config = Ring.ForBrain();
            var voice = Ring.Speech.Id + Ring.Works(Ring.Speech);
            config["learn"] = Learns;
            config["effort"] = prefs.Text("effort", "low");
            config["mac_name"] = Environment.MachineName;
            AddPhoneKeys(config);
            AddAccounts(config);
            await brain.Start(config);
            if (mine != launches) return;
            speaksWith = voice;
            Setup = Setup.Ready;
            Afresh();
            KeepRelayNew(mine);
            KeepPlan(mine);
            SendSpot();
            if (vault is not null) _ = vault.AsWished();
            brain.Send("check_keys");
            brain.Send("skills");
            StartTools();
            brain.Send("phones");
            brain.Send("routines");
            if (HasSpotify) { Music("refresh"); brain.Send("music_find", new JsonObject { ["query"] = "" }); }
            SendSpeech();
            SendComputers();
            later(TimeSpan.FromMinutes(1), () => { if (mine == launches) restarts = 0; });
        }
        catch (OperationCanceledException) { return; }
        catch (Exception e) { if (mine != launches) return; (Setup, Why, Fault) = (Setup.Failed, e.Message, e); }
        finally { if (mine == launches) launching = false; }
        Say(Part.All);
        await Listen();
    }

    public Task Retry() { restarts = 0; return Launch(); }

    private async Task Again()
    {
        if (KeysAway) Setup = Setup.Starting;
        (writing, unheard, Phase) = (false, false, Phase.Asleep);
        if (line is not null) Ended();
        if (restarts++ < 3) { await Launch(true); return; }
        (Setup, Why) = (Setup.Failed, "Eevee’s brain keeps stopping. Try again, or look at the log.");
        Say(Part.All);
    }

    private string speaksWith = "";

    private async Task KeysChanged()
    {
        if (!Ring.CanWrite) { await Launch(); return; }
        if (Setup == Setup.Ready && !launching && speaksWith == Ring.Speech.Id + Ring.Works(Ring.Speech))
        {
            var all = Ring.ForBrain();
            var some = new JsonObject();
            foreach (var n in new[] { "accounts", "mind", "mind_talk", "work_mind", "work_model" }) some[n] = all[n]?.DeepClone();
            brain.Send("minds", some);
            brain.Send("check_keys");
            return;
        }
        if (Setup != Setup.NeedsKeys || !launching && Ring.CanWrite) await Launch(Setup == Setup.Ready);
    }

    public void Stop() { launches++; ear?.Stop(); sound?.End(); uplink.Close(); line = null; brain.Stop(); }

    public void Go(Place to)
    {
        Place = to;
        if (to is Place.Past p) { PastMoments = []; brain.Send("talk", new JsonObject { ["id"] = p.Id }); }
        Say(Part.Place);
    }

    public void Open(Talk t) { if (t.Id == CurrentTalk && moments.Count > 0) Go(new Place.Chat()); else Go(new Place.Past(t.Id)); }

    private int Add(What what) { moments.Add(new Moment(++count, what)); return count; }
    private int Last(int? id) => id is int i ? moments.FindLastIndex(m => m.Id == i) : -1;

    public bool Type(string given, bool tapped = false, string letter = "")
    {
        var text = given.Trim();
        var with = Giving;
        if (text.Length == 0 && with.Count > 0) text = with.All(IsPicture) ? "Look at this." : "Look at this file.";
        if (text.Length == 0 || Setup != Setup.Ready || NoKeys()) return false;
        if (launching) { Report("Eevee is starting again. Send it in a moment."); return false; }
        moments.RemoveAll(m => m.What is What.Failed);
        if (Place is Place.Past p) CarryOn(p.Id);
        Place = new Place.Chat();
        if (with.Count > 0)
        {
            brain.Send("handed", new JsonObject { ["paths"] = new JsonArray([.. with.Select(x => (JsonNode)x)]) });
            Add(new What.Given(with));
            Giving = [];
        }
        var message = new JsonObject { ["text"] = text };
        if (tapped) message["tapped"] = true; else if (Correcting is not null) message["instead_of"] = Correcting;
        if (letter.Length > 0) message["letter"] = letter;
        Correcting = null;
        brain.Send("text", message);
        Write();
        Say(Part.Chat | Part.Place | Part.Given);
        return true;
    }

    public void AskAgain()
    {
        if (launching || moments.LastOrDefault(m => m.What is What.Mine)?.What is not What.Mine last) return;
        moments.RemoveAll(m => m.What is What.Failed);
        brain.Send("text", new JsonObject { ["text"] = last.Text, ["again"] = true });
        Write();
        Say(Part.Chat);
    }

    private void Write()
    {
        if (writing || Talking) { unheard = writing; return; }
        writing = true;
        brain.Write(OnNewPage ? "new" : CurrentTalk?.ToString() ?? "", () =>
        {
            (writing, Phase) = (false, Phase.Asleep);
            if (unheard && Setup == Setup.Ready) { unheard = false; Write(); }
            Say(Part.Phase);
        });
    }

    public void Interrupt() => brain.Send("interrupt");
    public void Correct(string? text) { Correcting = text; Say(Part.Given); }

    public static bool IsPicture(string path) => Path.GetExtension(path).ToLowerInvariant() is ".png" or ".jpg" or ".jpeg" or ".webp" or ".gif" or ".bmp" or ".tif" or ".tiff" or ".heic";
    public const int MostGiven = 8;

    public void Give(IEnumerable<string> paths)
    {
        var all = Giving.Concat(paths.Where(Path.IsPathFullyQualified)).Distinct().ToList();
        if (all.Count > MostGiven) Report($"Up to {MostGiven} at a time.");
        Giving = [.. all.Take(MostGiven)];
        Say(Part.Given);
    }

    public void TakeOff(string path) { Giving = [.. Giving.Where(p => p != path)]; Say(Part.Given); }

    public void NewChat() { brain.Send("new_talk"); Clear(); Page++; Go(new Place.Chat()); Say(Part.Chat | Part.Given); }

    private void Clear()
    {
        foreach (var id in cards.Where(c => !c.Value.Waits).Select(c => c.Key).ToList()) cards.Remove(id);
        moments = [.. moments.Where(m => m.What is What.Shows s && cards.ContainsKey(s.Card))];
        (mine, hers, CurrentTalk, Correcting, Used) = (null, null, null, null, null);
    }

    public void CarryOn(int id)
    {
        brain.Send("continue_talk", new JsonObject { ["id"] = id });
        var said = PastMoments;
        var shown = said.Select(m => (m.What as What.Shows)?.Card).OfType<string>().Where(cards.ContainsKey).ToDictionary(c => c, c => cards[c]);
        Clear();
        foreach (var (k, v) in shown) cards[k] = v;
        moments = [.. said, .. moments];
        (CurrentTalk, Page) = (id, Page + 1);
    }

    public void Delete(Talk t) { Talks = [.. Talks.Where(x => x.Id != t.Id)]; brain.Send("delete_talk", new JsonObject { ["id"] = t.Id }); if (Place is Place.Past p && p.Id == t.Id) Go(new Place.Chat()); if (CurrentTalk == t.Id) { Clear(); Page++; Say(Part.Chat | Part.Given); } Say(Part.Talks); }
    public void DeleteAll() { Talks = []; brain.Send("delete_talks"); Clear(); Page++; Go(new Place.Chat()); Say(Part.Talks | Part.Chat | Part.Given); }
    public void Rename(Talk t, string title) { if (title.Trim() is not { Length: > 0 } name) return; Talks = [.. Talks.Select(x => x.Id == t.Id ? x with { Title = name } : x)]; brain.Send("rename_talk", new JsonObject { ["id"] = t.Id, ["title"] = name }); Say(Part.Talks); }
    public void Pin(Talk t) { Talks = [.. Talks.Select(x => x.Id == t.Id ? x with { Pinned = !t.Pinned } : x)]; brain.Send("pin_talk", new JsonObject { ["id"] = t.Id, ["on"] = !t.Pinned }); Say(Part.Talks); }
    public void Older() { if (MoreTalks && asksOlder is null && Talks.Count > 0) { asksOlder = Talks[^1].Id; brain.Send("talks_more", new JsonObject { ["before"] = asksOlder }); } }
    public void Find(string query) { Query = query.Trim(); if (Query.Length == 0) Found = []; else brain.Send("find_talks", new JsonObject { ["query"] = Query }); Say(Part.Found); }

    public void Approve(string id, IReadOnlyDictionary<string, string> fields) => brain.Send("approve", new JsonObject { ["id"] = id, ["fields"] = Fields(fields) });
    public void Edited(string id, IReadOnlyDictionary<string, string> fields) => brain.Send("edited", new JsonObject { ["id"] = id, ["fields"] = Fields(fields) });
    private static JsonObject Fields(IReadOnlyDictionary<string, string> all) { var o = new JsonObject(); foreach (var (k, v) in all) o[k] = v; return o; }

    public void Dismiss(string id)
    {
        if (cards.GetValueOrDefault(id) is { Waits: true }) brain.Send("reject", new JsonObject { ["id"] = id });
        else if (cards.GetValueOrDefault(id) is { Kind: "task" } c && c.Data.Text("status") == "working") brain.Send("cancel_job", new JsonObject { ["id"] = id });
        Remove(id);
    }

    private void Remove(string id) { cards.Remove(id); moments.RemoveAll(m => m.What is What.Shows s && s.Card == id); Say(Part.Cards | Part.Chat); if (floating.Contains(id)) PutDown(id); }

    public void Think(Service s, string model) => brain.Send("choose_model", new JsonObject { ["service"] = s.Id, ["model"] = model, ["fresh"] = OnNewPage });
    public void Weigh(string effort) { prefs.Set("effort", effort); brain.Send("choose_effort", new JsonObject { ["effort"] = effort }); }

    public string Name { get => prefs.Text("name"); set { prefs.Set("name", value.Trim()); SendSpeech(); } }
    public string CallsYou { get => prefs.Text("callsYou", "boss"); set { prefs.Hold("callsYou", value.Trim()); SendSpeech(); } }
    public bool AnswersAloud { get => prefs.Yes("answersAloud", true); set { prefs.Set("answersAloud", value); SendSpeech(); } }
    public bool Learns { get => prefs.Yes("learns", true); set { prefs.Set("learns", value); brain.Send("learn", new JsonObject { ["on"] = value }); } }
    public string Voice { get => prefs.Text("voice." + Ring.Speech.Id, Ring.Speech == Service.ElevenLabs ? "EXAVITQu4vr4xnSDxMaL" : Ring.Speech == Service.ThisPC ? Near.FirstOrDefault()?.Id ?? "" : "aura-2-thalia-en"); set { prefs.Set("voice." + Ring.Speech.Id, value); SendSpeech(); } }
    public string English { get => prefs.Text("english", UsualEnglish(System.Globalization.RegionInfo.CurrentRegion.TwoLetterISORegionName)); set { prefs.Set("english", value); SendSpeech(); } }
    public static string UsualEnglish(string region) => region switch { "IN" or "LK" or "NP" or "BD" or "PK" => "en-IN", "GB" or "IE" => "en-GB", "AU" or "NZ" => "en-AU", _ => "en-US" };
    private void SendSpeech() => brain.Send("speech", new JsonObject { ["name"] = Name, ["voice"] = Voice, ["language"] = English, ["expect"] = ExpectsNames, ["answers"] = AnswersAloud, ["calls_you"] = CallsYou });

    public void Forget(Fact f) { Facts = [.. Facts.Where(x => x != f)]; brain.Send("forget", new JsonObject { ["id"] = f.Id }); Say(Part.Memory); }
    public void ForgetEverything() => brain.Send("forget_everything");
    public void AskSpending() => brain.Send("spending");

    private void Tell(string text, bool problem)
    {
        (Notice, IsProblem) = (text, problem);
        Say(Part.Notice);
        later(problem ? TimeSpan.FromSeconds(9) : TimeSpan.FromSeconds(Math.Max(3, text.Length / 14.0)), () => { if (Notice == text) { Notice = null; Say(Part.Notice); } });
    }

    public void Report(string text) => Tell(text, true);
    public void Mention(string text) => Tell(text, false);

    private IReadOnlyList<Moment> Woven(JsonObject e, int most)
    {
        List<What> made = [];
        var left = new Queue<(string Id, int After)>(e.Objects("shown").Select(s =>
        {
            var (name, after) = (s.Text("id"), s.Whole("after") ?? int.MaxValue);
            var id = name is "files" or "songs" or "music" ? $"{name}-{e.Whole("id")}" : name;
            if (after > most || name.Length == 0 || s.Text("kind").Length == 0) return ("", 0);
            cards[id] = new Card(id, s.Text("kind"), s.Inside("data") ?? []);
            return (id, after);
        }).Where(x => x.Item1.Length > 0).OrderBy(x => x.Item2));
        void Put(int upTo) { while (left.Count > 0 && left.Peek().After <= upTo) made.Add(new What.Shows(left.Dequeue().Id)); }
        Put(0);
        var n = 0;
        foreach (var t in e.Objects("turns").Take(most))
        {
            if (t.Text("who") != "User") made.Add(new What.Eevee(t.Text("text")));
            else if (made.Count > 0 && made[^1] is What.Mine said) made[^1] = new What.Mine(said.Text + " " + t.Text("text"));
            else made.Add(new What.Mine(t.Text("text")));
            Put(++n);
        }
        Put(int.MaxValue);
        return [.. made.Select(w => new Moment(++count, w, true))];
    }

    private async Task Reply(string kind, JsonObject e)
    {
        JsonObject said;
        try { said = await answers[kind](e); } catch (Exception why) { said = new JsonObject { ["problem"] = why.Message, ["error"] = why.Message }; }
        said["id"] = e["id"]?.DeepClone();
        if (e.Text("id").Length > 0) brain.Send("answer", said);
    }

    private void Handle(JsonObject e)
    {
        var type = e.Text("type");
        if (answers.ContainsKey(type)) { _ = Reply(type, e); return; }
        if (FromPhones(e) || FromLists(e) || FromTools(e) || FromExtras(e) || FromMore(e)) return;
        switch (type)
        {
            case "state":
                if (!Enum.TryParse<Phase>(e.Text("state"), true, out var next)) break;
                if (next == Phase.Asleep && Talking) break;
                Phase = next;
                if (next == Phase.Thinking) (hers, unheard) = (null, false);
                if (next == Phase.Listening) Caption = "";
                Say(Part.Phase);
                break;
            case "user_text":
                var final = e.Yes("final");
                hers = null;
                var heard = before + e.Text("text");
                if (Last(mine) is >= 0 and var at) moments[at] = moments[at] with { What = new What.Mine(heard) }; else mine = Add(new What.Mine(heard));
                if (final) (mine, before) = (null, "");
                if (Overlaid && Captions) Caption = heard;
                if (final) Feel(heard);
                Say(Part.Chat);
                break;
            case "false_wake":
                if (moments.Count > 0 && moments[^1].What is What.Mine) moments.RemoveAt(moments.Count - 1);
                (mine, Caption) = (null, "");
                Clear(0);
                Say(Part.Chat);
                break;
            case "eevee_text":
                var written = e.Yes("written");
                var piece = written ? e.Text("text") : e.Text("text").Trim();
                if (piece.Length == 0 || hers is null && string.IsNullOrWhiteSpace(piece)) break;
                if (Last(hers) is >= 0 and var i && moments[i].What is What.Eevee said) moments[i] = moments[i] with { What = new What.Eevee(written ? said.Text + piece : Words.Unlinked(said.Text + " " + piece)) };
                else hers = Add(new What.Eevee(written ? piece : Words.Unlinked(piece)));
                if (Overlaid && Captions) Caption = piece.Trim();
                Say(Part.Chat);
                break;
            case "eevee_line":
                if (Last(hers) is >= 0 and var l && e.Text("text") is { Length: > 0 } line) moments[l] = moments[l] with { What = new What.Eevee(line) };
                hers = null;
                Say(Part.Chat);
                break;
            case "card":
                if (Card.Of(e) is not { } card) break;
                var known = cards.ContainsKey(card.Id);
                cards[card.Id] = card;
                if (known && card.Kind is "songs" or "inbox" or "files" or "music") moments.RemoveAll(m => m.What is What.Shows s && s.Card == card.Id);
                if (!moments.Any(m => m.What is What.Shows s && s.Card == card.Id)) Add(new What.Shows(card.Id));
                Say(Part.Cards | Part.Chat);
                Float(card);
                break;
            case "say": if (Talking) sound?.Say(e.Text("text"), English); break;
            case "put_away": Goodbye(); break;
            case "card_removed": Remove(e.Text("id")); break;
            case "model_now": thinks = Chosen.Of(e); prefs.Set("effort", thinks.Effort); Say(Part.Model); break;
            case "default_wanted": _ = Wanted(e.Text("service"), e.Text("model")); break;
            case "room": Used = e.Whole("used"); Say(Part.Model); break;
            case "copy": Copies?.Invoke(e.Text("text")); break;
            case "open_link": if (Words.IsWeb(e.Text("url"))) Opens?.Invoke(e.Text("url")); break;
            case "open_path": Opens?.Invoke(e.Text("path")); break;
            case "open_eevee": OpensPart?.Invoke(e.Text("part")); break;
            case "notice": Mention(e.Text("message")); break;
            case "memories": Facts = [.. e.Objects("items").Where(m => m.Whole("id") is not null).Select(m => new Fact(m.Whole("id")!.Value, m.Text("text")))]; Say(Part.Memory); break;
            case "spending": Spending = e; Say(Part.Spending); break;
            case "talks":
                IReadOnlyList<Talk> newest = [.. e.Objects("items").Select(Talk.Of).OfType<Talk>()];
                var more = e.Yes("more");
                var all = Talk.Joined(Talks, newest, more);
                if (all.Count == newest.Count) MoreTalks = more;
                (Talks, asksOlder) = (all, null);
                if (moments.Count > 0 && e.Whole("current") is int now) CurrentTalk = now;
                Say(Part.Talks);
                break;
            case "talks_older":
                if (asksOlder is null || asksOlder != e.Whole("before")) break;
                asksOlder = null;
                var have = Talks.Select(t => t.Id).ToHashSet();
                Talks = [.. Talks, .. e.Objects("items").Select(Talk.Of).OfType<Talk>().Where(t => !have.Contains(t.Id))];
                MoreTalks = e.Yes("more");
                Say(Part.Talks);
                break;
            case "talks_found":
                if (e.Text("query") != Query) break;
                Found = [.. e.Objects("items").Select(t => (Talk.Of(t), t.Text("text"))).Where(x => x.Item1 is not null).Select(x => (x.Item1!, x.Item2))];
                Say(Part.Found);
                break;
            case "talk_now":
                var id = e.Whole("id");
                if (id == CurrentTalk && moments.Count > 0 && e.Yes("same")) break;
                if (id is not int there) { if (CurrentTalk is not null) { Clear(); Page++; Say(Part.Chat | Part.Given); } break; }
                joining = (there, e.Whole("turns") ?? 0, count);
                brain.Send("talk", new JsonObject { ["id"] = there });
                break;
            case "talk":
                if (e.Whole("id") is not int which) break;
                if (joining is { } j && j.Id == which)
                {
                    joining = null;
                    var since = moments.Where(m => m.Id > j.Mark || m.What is What.Shows s && cards.GetValueOrDefault(s.Card)?.Waits == true).ToList();
                    moments = [.. Woven(e, j.Turns), .. since];
                    (CurrentTalk, Page) = (which, Page + 1);
                    Say(Part.Chat);
                }
                if (Place is Place.Past p && p.Id == which) { PastMoments = Woven(e, int.MaxValue); Say(Part.Chat); }
                break;
            case "job_done": if (Place is Place.Past q && e.Whole("talk") == q.Id) brain.Send("talk", new JsonObject { ["id"] = q.Id }); break;
            case "keys":
                if (e.Text("speech") == "rejected") Ring.Refused(Ring.Speech);
                if (e.Text("thinking") == "rejected") { Ring.Refused(Service.Of(thinks.Company) ?? Ring.Mind); if (!Ring.CanWrite) { Setup = Setup.NeedsKeys; Introduce(Needed); } }
                break;
            case "error":
                var why = e.Text("message") is { Length: > 0 } m ? m : "Something went wrong.";
                if (!e.Yes("failed")) { Report(why); break; }
                moments.RemoveAll(x => x.What is What.Failed);
                Add(new What.Failed(why, Service.Of(e.Text("credit"))));
                Say(Part.Chat);
                break;
            default: Others?.Invoke(e); break;
        }
    }

    private async Task Wanted(string service, string model)
    {
        await Ring.Stock();
        if (Service.Of(service) is { } s && Ring.Has(s, model)) Ring.Choose(s, model);
    }
}
