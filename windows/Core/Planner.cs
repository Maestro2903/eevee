using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;

namespace Eevee;

public sealed record Plan(string Id, string Title, DateTimeOffset Start, DateTimeOffset? End, bool AllDay, string Place, IReadOnlyList<string> Guests, bool CanChange, bool Repeats)
{
    public static DateTimeOffset? Date(string text)
    {
        var day = text.Length <= 10;
        return DateTime.TryParseExact(day ? text : text[..Math.Min(16, text.Length)], day ? "yyyy-MM-dd" : "yyyy-MM-dd'T'HH:mm", CultureInfo.InvariantCulture, DateTimeStyles.None, out var at) ? new DateTimeOffset(DateTime.SpecifyKind(at, DateTimeKind.Local)) : null;
    }

    public static Plan? Of(JsonObject d)
    {
        var whole = d.Yes("all_day");
        DateTimeOffset? Time(string text) => whole ? Date(text) : DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.None, out var at) ? at.ToLocalTime() : null;
        return d.Text("id") is not { Length: > 0 } id || Time(d.Text("start")) is not { } start ? null
            : new(id, d.Text("title") is { Length: > 0 } t ? t : "Untitled", start, Time(d.Text("end")), whole, d.Text("where"), [.. (d["guests"] as JsonArray ?? []).Select(g => g is JsonObject o ? o.Text("email") : g?.ToString() ?? "").Where(g => g.Length > 0)], !d.Has("can_change") || d.Yes("can_change"), d.Yes("repeats"));
    }

    public static DateTimeOffset Later(DateTimeOffset day, int days) => new(DateTime.SpecifyKind(day.LocalDateTime.AddDays(days), DateTimeKind.Local));

    public string Handle => "google:" + Id;
    public string When => AllDay ? $"{Start:D}, all day" : $"{Start:D} at {Start:t}";
    public string Line => $"{Title}, {When}";

    public JsonObject Spoken()
    {
        var d = new JsonObject { ["title"] = Title, ["kind"] = "event", ["when"] = When, ["calendar"] = "Google" };
        if (End is { } end && !AllDay) d["until"] = end.ToString("t");
        if (Place.Length > 0) d["place"] = Place;
        if (CanChange) d["id"] = Handle; else d["cannot_be_changed"] = "true";
        if (Repeats) d["repeats"] = "true";
        if (Guests.Count > 0) d["guests"] = string.Join(", ", Guests);
        return d;
    }

    public JsonObject Fields() => new()
    {
        ["title"] = Title, ["start"] = Start.ToString(AllDay ? "yyyy-MM-dd" : "yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture), ["minutes"] = AllDay || End is not { } end ? "" : Math.Max(1, (int)(end - Start).TotalMinutes).ToString(CultureInfo.InvariantCulture),
        ["where"] = Place, ["guests"] = string.Join(", ", Guests),
    };

    public Plan With(JsonObject fields)
    {
        string Given(string name, string had) => fields.Has(name) ? fields.Text(name).Trim() : had;
        var title = Given("title", Title);
        if (title.Length == 0) throw new SignInProblem("An event needs a name.");
        var when = fields.Text("start").Trim().Replace(' ', 'T');
        if (Date(when) is not { } start) throw new SignInProblem("That isn’t a date and time.");
        var whole = when.Length <= 10;
        var days = Math.Max(1, (int)Math.Round(((End ?? Start.AddHours(1)) - Start).TotalDays));
        var length = AllDay ? TimeSpan.FromHours(1) : (End ?? Start.AddHours(1)) - Start;
        if (int.TryParse(fields.Text("minutes").Trim(), CultureInfo.InvariantCulture, out var minutes)) length = TimeSpan.FromMinutes(Math.Max(1, minutes));
        return this with { Title = title, Start = start, AllDay = whole, End = whole ? Later(start, AllDay ? days : 1) : start + length, Place = Given("where", Place), Guests = fields.Has("guests") ? [.. fields.Text("guests").Split(',', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries)] : Guests };
    }

    public JsonObject Shown() => new() { ["title"] = Title, ["when"] = AllDay ? "All day" : End is { } e ? $"{Start:t} to {e:t}" : Start.ToString("t"), ["day"] = Start.ToString("dddd d MMMM"), ["place"] = Place };
}

public abstract record GoogleState
{
    public sealed record Idle : GoogleState;
    public sealed record Busy(string With) : GoogleState;
    public sealed record Failed(string Why) : GoogleState;
}

public sealed record Ringer(string Id, string Title, DateTimeOffset At, bool Reminder, double Total = 0);

public sealed partial class Assistant
{
    private readonly Dictionary<string, Plan> known = [];
    private readonly List<Ringer> ringers = [];
    private HttpClient web = new() { Timeout = TimeSpan.FromSeconds(40) };
    private CancellationTokenSource? signing;
    private Func<string, Task<string?>> quits = _ => Task.FromResult<string?>(NotYet);
    private Action<string> browser = _ => { };

    public GoogleAccess? Google { get; private set; }
    public GoogleState GoogleState { get; private set; } = new GoogleState.Idle();
    public IReadOnlyList<Ringer> Ringers => ringers;
    public DateTimeOffset? NextRing => ringers.Count > 0 ? ringers.Min(r => r.At) : null;
    public event Action<Ringer, bool>? Rings;

    public void Use(Action<string> browser, Func<string, Task<string?>> quits, HttpMessageHandler? by = null)
    {
        (this.browser, this.quits) = (browser, quits);
        if (by is not null) web = new HttpClient(by, false) { Timeout = TimeSpan.FromSeconds(40) };
        Google = GoogleAccess.Of(safe?.Read("google") ?? "");
        foreach (var d in (Json.Read(prefs.Text("reminders"))?.Objects("items") ?? []).Where(d => d.Text("id").Length > 0 && d.Number("at") is not null))
            ringers.Add(new(d.Text("id"), d.Text("title"), DateTimeOffset.FromUnixTimeSeconds((long)Math.Clamp(d.Number("at")!.Value, 0, 4e9)), true));
        Answer("timer", e => Task.FromResult(Countdown(e)));
        Answer("quit_app", async e => await this.quits(e.Text("name")) is { } why ? new JsonObject { ["error"] = why } : new JsonObject { ["quit"] = e.Text("name") });
        Answer("add_reminder", e => Task.FromResult(Remind(e)));
        Answer("calendar", async e =>
        {
            if (Plan.Date(e.Text("first_day")) is not { } first) return Wrong("That isn't a date.");
            var days = Math.Clamp(e.Whole("days") ?? 1, 1, 31);
            var notes = ringers.Where(r => r.Reminder && r.At >= first && r.At < Plan.Later(first, days)).Select(r => (JsonNode)new JsonObject { ["title"] = r.Title, ["kind"] = "reminder", ["when"] = $"{r.At.ToLocalTime():D} at {r.At.ToLocalTime():t}" }).ToList();
            if (Google is null) return new JsonObject { ["plans"] = new JsonArray([.. notes]), ["google_calendar"] = "Not connected. The user can connect Google in Eevee's Settings, under Accounts." };
            var plans = await Plans(first, Plan.Later(first, days));
            if (plans.Count > 0) Present("agenda", "agenda", new JsonObject { ["items"] = new JsonArray([.. plans.Select(p => (JsonNode)p.Shown())]) });
            return new JsonObject { ["plans"] = new JsonArray([.. plans.Select(p => (JsonNode)p.Spoken()), .. notes]), ["google_calendar"] = "Connected and included.", ["note"] = "Information only." };
        });
        Answer("coming", async e =>
        {
            var (now, hours) = (DateTimeOffset.Now, Math.Clamp(e.Whole("hours") ?? 26, 1, 48));
            return new JsonObject { ["events"] = Google is null ? [] : new JsonArray([.. (await Plans(now, now.AddHours(hours))).Where(p => !p.AllDay && p.Start > now.AddMinutes(-1)).Select(p => (JsonNode)new JsonObject { ["title"] = p.Title, ["at"] = p.Start.ToUnixTimeSeconds() })]) };
        });
        Answer("find_event", e => { var p = Event(e.Text("event")); return Task.FromResult(new JsonObject { ["fields"] = p.Fields(), ["line"] = p.Line, ["repeats"] = p.Repeats }); });
        Answer("change_event", async e =>
        {
            var old = Event(e.Text("event"));
            var now = old.With(e.Inside("fields") ?? []);
            var what = new JsonObject { ["do"] = "event_edit", ["id"] = old.Id };
            if (now.Title != old.Title) what["title"] = now.Title;
            if (now.Place != old.Place) what["where"] = now.Place;
            if (!now.Guests.SequenceEqual(old.Guests)) what["guests"] = new JsonArray([.. now.Guests.Select(g => (JsonNode)g)]);
            if (now.Start != old.Start || now.End != old.End || now.AllDay != old.AllDay) (what["start"], what["end"], what["zone"]) = (Stamp(now.Start, now.AllDay), Stamp(now.End!.Value, now.AllDay), Zone);
            await AskGoogle(HttpMethod.Post, Google!, what);
            known[old.Handle] = now;
            return new JsonObject { ["changed"] = true };
        });
        Answer("delete_events", async e =>
        {
            var all = e.Texts("events").Select(Event).ToList();
            foreach (var p in all) { await AskGoogle(HttpMethod.Post, Google!, new JsonObject { ["do"] = "event_delete", ["id"] = p.Id }); known.Remove(p.Handle); }
            Remove("agenda");
            return new JsonObject { ["deleted"] = all.Count };
        });
        Answer("add_event", async e =>
        {
            if (Google is null) return Wrong("The calendar needs Google. The user can connect it in Eevee's Settings, under Accounts.");
            if (Plan.Date(e.Text("start")) is not { } start) return Wrong("That isn't a date and time.");
            var said = await AskGoogle(HttpMethod.Post, Google, new JsonObject
            {
                ["do"] = "event_add", ["title"] = e.Text("title"), ["start"] = Stamp(start, false), ["end"] = Stamp(start.AddMinutes(Math.Max(1, e.Whole("minutes") ?? 60)), false), ["zone"] = Zone,
                ["where"] = e.Text("place"), ["guests"] = new JsonArray([.. e.Texts("guests").Select(g => (JsonNode)g)]),
            });
            if (said.Inside("event") is not { } made || Plan.Of(made) is not { } plan) return Wrong("Google didn’t say whether it was added. Look in your calendar before trying again.");
            known[plan.Handle] = plan;
            if (e.Texts("guests").Count == 0) Present("added-" + plan.Handle, "added", new JsonObject { ["title"] = plan.Title, ["when"] = plan.When, ["to"] = "Google Calendar", ["undo"] = plan.Handle });
            return new JsonObject { ["added"] = plan.Spoken() };
        });
    }

    private static JsonObject Wrong(string why) => new() { ["error"] = why };
    private static string Stamp(DateTimeOffset at, bool day) => at.ToString(day ? "yyyy-MM-dd" : "yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture);
    private static string Zone => TimeZoneInfo.Local.HasIanaId ? TimeZoneInfo.Local.Id : TimeZoneInfo.TryConvertWindowsIdToIanaId(TimeZoneInfo.Local.Id, out var name) ? name : "UTC";

    private Plan Event(string handle)
    {
        if (Google is null || !known.TryGetValue(handle, out var p)) throw new SignInProblem("There’s no event with that id. Look with see_calendar first.");
        return p.CanChange ? p : throw new SignInProblem($"“{p.Title}” is in a calendar Eevee can’t change.");
    }

    private DateTimeOffset looked = DateTimeOffset.MinValue;
    public IReadOnlyList<Plan> Today { get; private set; } = [];

    public async Task LoadToday()
    {
        var now = DateTimeOffset.Now;
        if (Google is null) { if (Today.Count > 0) { Today = []; Say(Part.Google); } return; }
        if (now - looked < TimeSpan.FromMinutes(5) && looked.Date == now.Date) return;
        looked = now;
        var first = new DateTimeOffset(now.Date);
        try { Today = await Plans(first, Plan.Later(first, 1)); } catch (Exception e) when (e is SignInProblem or TaskCanceledException or HttpRequestException) { looked = DateTimeOffset.MinValue; return; }
        Say(Part.Google);
    }

    private async Task<IReadOnlyList<Plan>> Plans(DateTimeOffset from, DateTimeOffset to)
    {
        var said = await AskGoogle(HttpMethod.Post, Google!, new JsonObject { ["do"] = "events", ["from"] = Stamp(from, false), ["to"] = Stamp(to, false) });
        IReadOnlyList<Plan> all = [.. said.Objects("items").Select(Plan.Of).OfType<Plan>().Where(p => p.Start < to && (p.End ?? p.Start) >= from).OrderBy(p => p.Start)];
        foreach (var p in all) known[p.Handle] = p;
        return all;
    }

    private async Task<JsonObject> AskGoogle(HttpMethod how, GoogleAccess access, JsonObject? body, CancellationToken until = default)
    {
        if (relays?.Invoke("").Kept is not { } relay) throw new SignInProblem("This needs your relay on Cloudflare. Set it up under Phone first.");
        using var ask = new HttpRequestMessage(how, relay.Url + "/google") { Headers = { { "Authorization", "Bearer " + relay.Mac }, { "X-Eevee-Key", access.Lock } } };
        if (body is not null) ask.Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json");
        try
        {
            using var reply = await web.SendAsync(ask, until);
            var given = Json.Read(await reply.Content.ReadAsStringAsync(until));
            if (given is null && reply.StatusCode == System.Net.HttpStatusCode.NotFound) throw new SignInProblem("Your relay needs an update for this. Connect it again under Phone.");
            return reply.IsSuccessStatusCode ? given ?? [] : throw new SignInProblem(given?.Text("problem") is { Length: > 0 } why ? why : "Your relay refused that. Connect it again under Phone.");
        }
        catch (Exception e) when (e is HttpRequestException || e is OperationCanceledException && !until.IsCancellationRequested) { throw new SignInProblem("Your relay couldn’t be reached. Check your connection, then try again."); }
    }

    public async Task ConnectGoogle(string client, string secret)
    {
        (client, secret) = (client.Trim(), secret.Trim());
        void Now(GoogleState s) { GoogleState = s; Say(Part.Google); }
        if (GoogleAccess.Wrong(client, secret) is { } wrong) { Now(new GoogleState.Failed(wrong)); return; }
        signing?.Cancel();
        var mine = signing = new CancellationTokenSource();
        Now(new GoogleState.Busy("Waiting for your browser"));
        try
        {
            var made = await GoogleAccess.SignIn(web, client, secret, browser, mine.Token);
            Now(new GoogleState.Busy("Locking it on your Cloudflare"));
            await AskGoogle(HttpMethod.Put, made, new JsonObject { ["sealed"] = made.Sealed() }, mine.Token);
            made = made with { Address = (await AskGoogle(HttpMethod.Post, made, new JsonObject { ["do"] = "me" }, mine.Token)).Text("address") };
            if (safe?.Write("google", made.Kept()) != true) throw new SignInProblem("It couldn’t be kept on this PC.");
            Google = made;
            Now(new GoogleState.Idle());
            await GoogleChanged();
        }
        catch (OperationCanceledException) { if (ReferenceEquals(signing, mine)) Now(new GoogleState.Idle()); }
        catch (SignInProblem e) { if (ReferenceEquals(signing, mine)) Now(new GoogleState.Failed(e.Message)); }
    }

    public void StopSignIn() => signing?.Cancel();

    public async Task DisconnectGoogle()
    {
        if (Google is not { } old) return;
        safe?.Write("google", "");
        Google = null;
        known.Clear();
        Say(Part.Google);
        try { await AskGoogle(HttpMethod.Delete, old, null); } catch (SignInProblem) { }
        try { (await web.PostAsync("https://oauth2.googleapis.com/revoke", new FormUrlEncodedContent(new Dictionary<string, string> { ["token"] = old.Refresh }))).Dispose(); } catch (Exception e) when (e is HttpRequestException or OperationCanceledException) { }
        await GoogleChanged();
    }

    private async Task GoogleChanged() { (Mail, Opened, Writes) = (Letters.None, null, null); if (line is not null) Ended(); await Launch(true); Say(Part.Mail | Part.Google); }

    public async Task SignInToOpenRouter()
    {
        signing?.Cancel();
        var mine = signing = new CancellationTokenSource();
        try { await Ring.Take(await OpenRouterSignIn.Run(web, browser, mine.Token), Service.OpenRouter); }
        catch (OperationCanceledException) { }
        catch (SignInProblem e) { Report(e.Message); }
    }

    public async Task SignInToChatGPT()
    {
        signing?.Cancel();
        var mine = signing = new CancellationTokenSource();
        try
        {
            var host = prefs.Text("chatgptHost");
            if (host.Length == 0) prefs.Set("chatgptHost", host = "urn:uuid:" + Guid.NewGuid());
            var plan = await ChatGPTPlan.SignIn(web, host, browser, mine.Token);
            if (!Ring.TakePlan(plan)) { Report("Windows didn’t keep the sign-in. Try again."); return; }
            try { if (await Ring.List(Service.ChatGPT, plan.Access) is { Count: > 0 } there && Ring.Pick(Service.ChatGPT).Length == 0 && there.All(m => m.Id != Service.ChatGPT.Usual)) prefs.Set("model.chatgpt", there[0].Id); }
            catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { }
            Ring.SignedIn();
        }
        catch (OperationCanceledException) { }
        catch (SignInProblem e) { Report(e.Message); }
    }

    private Task renewing = Task.CompletedTask;

    public Task RenewPlan()
    {
        if (renewing.IsCompleted) renewing = Renewing();
        return renewing;
    }

    private async Task Renewing()
    {
        Ring.SavePlan();
        if (vault is { On: true, IsOpen: false } || Ring.Plan is not { } plan || !Ring.Works(Service.ChatGPT) || plan.Until > DateTimeOffset.UtcNow.AddMinutes(15)) return;
        try
        {
            var now = await plan.Renewed(web);
            if (Ring.Plan?.Refresh != plan.Refresh) return;
            Ring.TakePlan(now, true);
            brain.Send("mind_key", new JsonObject { ["key"] = now.Access, ["service"] = "chatgpt" });
        }
        catch (Declined) { if (Ring.Plan?.Refresh == plan.Refresh) Ring.SignedOut(); }
        catch (Exception e) when (e is SignInProblem or TaskCanceledException) { }
    }

    private void KeepPlan(int mine) => later(TimeSpan.FromMinutes(5), () => { if (mine != launches) return; _ = RenewPlan(); KeepPlan(mine); });

    public async Task UndoAdded(string card, string what)
    {
        if (what.StartsWith("google:", StringComparison.Ordinal)) { await AskGoogle(HttpMethod.Post, Google ?? throw new SignInProblem("Google isn’t connected any more, so remove it in Google Calendar."), new JsonObject { ["do"] = "event_delete", ["id"] = what["google:".Length..] }); known.Remove(what); }
        else { ringers.RemoveAll(r => r.Id == what); KeepReminders(); }
        Remove(card);
    }

    private void Present(string id, string kind, JsonObject data)
    {
        cards[id] = new Card(id, kind, data);
        moments.RemoveAll(m => m.What is What.Shows s && s.Card == id);
        Add(new What.Shows(id));
        Say(Part.Cards | Part.Chat);
        Float(cards[id]);
    }

    private JsonObject Countdown(JsonObject e)
    {
        var (now, label) = (Now(), e.Text("label").Trim());
        JsonObject Left(Ringer r) => new() { ["label"] = r.Title, ["seconds_left"] = Math.Max(0, (int)Math.Round((r.At - now).TotalSeconds)) };
        switch (e.Text("action"))
        {
            case "start":
                var secs = e.Whole("seconds") ?? 0;
                if (secs is < 1 or > 86_400) return Wrong("A timer runs from one second to a day. Use a reminder for longer.");
                var made = new Ringer("timer-" + Guid.NewGuid(), label.Length > 0 ? label : "Timer", new DateTimeOffset(now).AddSeconds(secs), false, secs);
                ringers.Add(made);
                Present(made.Id, "timer", new JsonObject { ["title"] = made.Title, ["end"] = made.At.ToUnixTimeMilliseconds() / 1000.0 });
                Say(Part.Ringers);
                return new JsonObject { ["started"] = Left(made) };
            case "cancel":
                var fits = ringers.Where(r => !r.Reminder && (label.Length == 0 || r.Title.Contains(label, StringComparison.CurrentCultureIgnoreCase))).ToList();
                foreach (var r in fits) StopTimer(r.Id);
                return fits.Count == 0 ? Wrong("There is no such timer.") : new JsonObject { ["cancelled"] = new JsonArray([.. fits.Select(r => (JsonNode)r.Title)]) };
            default: return new JsonObject { ["timers"] = new JsonArray([.. ringers.Where(r => !r.Reminder).Select(r => (JsonNode)Left(r))]) };
        }
    }

    public void StopTimer(string id) { ringers.RemoveAll(r => r.Id == id); Remove(id); Say(Part.Ringers); }

    private JsonObject Remind(JsonObject e)
    {
        var (title, text) = (e.Text("title").Trim(), e.Text("due"));
        if (title.Length == 0) return Wrong("A reminder needs words.");
        if (text.Length == 0) return Wrong("On Windows a reminder needs a time. Ask when.");
        if (Plan.Date(text) is not { } due) return Wrong("That isn't a date and time.");
        if (due <= Now()) return Wrong("That time has already passed.");
        var made = new Ringer("note-" + Guid.NewGuid(), title, due, true);
        ringers.Add(made);
        KeepReminders();
        var when = $"{due:D} at {due:t}";
        Present("added-" + made.Id, "added", new JsonObject { ["title"] = title, ["when"] = when, ["to"] = "Reminders", ["undo"] = made.Id });
        return new JsonObject { ["added"] = new JsonObject { ["title"] = title, ["when"] = when, ["note"] = "Eevee tells them then, if it is running on this PC." } };
    }

    private void KeepReminders()
    {
        var left = ringers.Where(r => r.Reminder).ToList();
        prefs.Set("reminders", left.Count == 0 ? null : new JsonObject { ["items"] = new JsonArray([.. left.Select(r => (JsonNode)new JsonObject { ["id"] = r.Id, ["title"] = r.Title, ["at"] = r.At.ToUnixTimeSeconds() })]) }.ToJsonString());
        Say(Part.Ringers);
    }

    public void Tick()
    {
        var now = new DateTimeOffset(Now());
        var due = ringers.Where(r => r.At <= now).ToList();
        if (due.Count == 0) return;
        ringers.RemoveAll(due.Contains);
        foreach (var r in due)
        {
            if (!r.Reminder && cards.GetValueOrDefault(r.Id) is { } card) { card.Data["rang"] = true; cards[r.Id] = card with { Data = (JsonObject)card.Data.DeepClone() }; }
            Rings?.Invoke(r, now - r.At > TimeSpan.FromMinutes(2));
        }
        KeepReminders();
        Say(Part.Cards);
    }
}
