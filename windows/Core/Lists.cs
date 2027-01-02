using System.Globalization;
using System.Text.Json.Nodes;

namespace Eevee;

public sealed record Letter(string Id, string From, string Address, string ReplyTo, string Subject, DateTimeOffset? Date, bool Unread, string Text, IReadOnlyList<string> Attachments)
{
    public static Letter? Of(JsonObject d) => d.Text("id").Length == 0 ? null : new(d.Text("id"), d.Text("from"), d.Text("address"), d.Text("reply_to") is { Length: > 0 } r ? r : d.Text("address"), d.Text("subject"),
        DateTimeOffset.TryParse(d.Text("date"), CultureInfo.InvariantCulture, DateTimeStyles.None, out var at) ? at : null, d.Yes("unread"), d.Text("text"), [.. (d["attachments"] as JsonArray ?? []).Select(a => a?.ToString() ?? "").Where(a => a.Length > 0)]);

    public string When(DateTimeOffset now) => Date is not { } d ? "" : d.LocalDateTime.Date == now.LocalDateTime.Date ? d.LocalDateTime.ToString("t") : d.LocalDateTime.ToString("d MMM");
}

public sealed record Letters(string Query, IReadOnlyList<Letter> Items, bool Loading, string? Problem)
{
    public static readonly Letters None = new("", [], false, null);
}

public sealed record Draft(string To, string Cc, string Bcc, string Subject, string Body, IReadOnlyList<string> Files, string? Answers, bool Sending = false, string? Problem = null)
{
    public static Draft Empty => new("", "", "", "", "", [], null);
    public static Draft Answer(Letter l) => Empty with { To = l.ReplyTo, Subject = l.Subject.StartsWith("re:", StringComparison.OrdinalIgnoreCase) ? l.Subject : "Re: " + l.Subject, Answers = l.Id };
    public bool Ready => To.Contains('@') && Body.Trim().Length > 0 && !Sending;
}

public sealed record Song(string Uri, string Title, string By, string Art)
{
    public static Song? Of(JsonObject d) => d.Text("uri").Length == 0 ? null : new(d.Text("uri"), d.Text("title"), d.Text("by"), d.Text("artwork"));
}

public sealed record Track(string Title, string Artist, string Art, bool Playing, double Position, double Duration, double Volume, bool Shuffling, bool Repeating, DateTime At)
{
    public static Track? Of(JsonObject? d, DateTime now) => d is null || d.Text("title").Length == 0 ? null : new(d.Text("title"), d.Text("artist"), d.Text("artwork"), d.Yes("playing"), d.Number("position") ?? 0, d.Number("duration") ?? 0, d.Number("volume") ?? 50, d.Yes("shuffling"), d.Yes("repeating"), now);
    public double Where(DateTime now) => Math.Clamp(Position + (Playing ? (now - At).TotalSeconds : 0), 0, Math.Max(Duration, Position));
    public static string Clock(double secs) { var s = (int)Math.Max(0, secs); return s >= 3600 ? $"{s / 3600}:{s / 60 % 60:00}:{s % 60:00}" : $"{s / 60}:{s % 60:00}"; }
}

public sealed record RoutineRun(DateTimeOffset At, double Stamp, string How, string Line, string Body, double Cost, bool Seen);

public sealed record Routine(string Id, string Name, string What, string Kind, IReadOnlyList<int> Days, int Every, int Date, string Once, int Hour, int Minute, bool On, bool Aloud, string Said, DateTimeOffset? Next, bool Running, string Why, IReadOnlyList<RoutineRun> Runs)
{
    public static Routine New(string name = "", string what = "", string kind = "daily", int hour = 8, int minute = 0, int[]? days = null) => new("", name, what, kind, days ?? [0], 3, 1, DateTime.Now.AddDays(1).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture), hour, minute, true, true, "", null, false, "", []);
    public static readonly IReadOnlyList<(string Id, string Name)> Kinds = [("daily", "Every day"), ("weekdays", "Weekdays"), ("weekends", "Weekends"), ("chosen", "Custom"), ("month", "Every month"), ("hours", "Through the day"), ("once", "Once")];

    private static DateTimeOffset At(double secs) => DateTimeOffset.FromUnixTimeMilliseconds((long)(Math.Clamp(secs, 0, 4e9) * 1000));

    public static Routine? Of(JsonObject d)
    {
        if (d.Text("name").Length == 0 || d.Inside("when") is not { } when) return null;
        var at = when.Text("at").Split(':').Select(p => int.TryParse(p, CultureInfo.InvariantCulture, out var n) ? n : 0).ToList();
        var days = (when["days"] as JsonArray ?? []).OfType<JsonValue>().Select(v => v.TryGetValue<int>(out var n) ? n : -1).Where(n => n is >= 0 and < 7).Distinct().Order().ToList();
        var kind = when.Text("kind") switch { "hours" => "hours", "month" => "month", "once" => "once", _ => days.Count == 7 ? "daily" : days.SequenceEqual([0, 1, 2, 3, 4]) ? "weekdays" : days.SequenceEqual([5, 6]) ? "weekends" : "chosen" };
        return new(d.Text("id"), d.Text("name"), d.Text("what"), kind, days, when.Whole("every") ?? 3, when.Whole("day") ?? 1, when.Text("date"), at.Count == 2 ? Math.Clamp(at[0], 0, 23) : 8, at.Count == 2 ? Math.Clamp(at[1], 0, 59) : 0,
            !d.Has("on") || d.Yes("on"), !d.Has("aloud") || d.Yes("aloud"), d.Text("said"), d.Number("next") is double n ? At(n) : null, d.Yes("running"), d.Text("why"),
            [.. d.Objects("runs").Where(r => r.Number("at") is not null && r.Text("how") is "done" or "quiet" or "failed" or "missed").Select(r => new RoutineRun(At(r.Number("at")!.Value), r.Number("at")!.Value, r.Text("how"), r.Text("line"), r.Text("body"), r.Number("cost") ?? 0, !r.Has("seen") || r.Yes("seen")))]);
    }

    public JsonObject Sent()
    {
        var when = new JsonObject { ["at"] = $"{Hour:00}:{Minute:00}" };
        JsonArray All(IEnumerable<int> days) => [.. days.Select(d => (JsonNode)d)];
        switch (Kind)
        {
            case "month": (when["kind"], when["day"]) = ("month", Date); break;
            case "hours": (when["kind"], when["every"]) = ("hours", Every); break;
            case "once": (when["kind"], when["date"]) = ("once", Once); break;
            default: (when["kind"], when["days"]) = ("days", All(Kind switch { "daily" => Enumerable.Range(0, 7), "weekdays" => Enumerable.Range(0, 5), "weekends" => [5, 6], _ => Days.Order() })); break;
        }
        return new JsonObject { ["id"] = Id, ["name"] = Name.Trim(), ["what"] = What.Trim(), ["when"] = when, ["on"] = On, ["aloud"] = Aloud };
    }

    public bool Ready => What.Trim().Length > 0 && (Kind != "chosen" || Days.Count > 0);
    public bool Unread => Runs.Any(r => !r.Seen);
    public bool Finished => Kind == "once" && !On && Runs.Count > 0;

    public string Coming(DateTime now)
    {
        if (!On || Next is not { } next) return Finished ? "Finished" : "Paused";
        var at = next.LocalDateTime;
        var time = at.ToString("t");
        return at.Date == now.Date ? $"Next today at {time}" : at.Date == now.Date.AddDays(1) ? $"Next tomorrow at {time}" : $"Next {at:dddd d MMMM} at {time}";
    }

    public static string Spent(double cost) => cost <= 0 ? "" : cost < 0.001 ? "Less than 0.1¢" : cost < 1 ? (cost * 100).ToString("0.0", CultureInfo.InvariantCulture) + "¢" : "$" + cost.ToString("0.00", CultureInfo.InvariantCulture);

    public static IEnumerable<(string Name, IReadOnlyList<Routine> Items)> Grouped(IReadOnlyList<Routine> all) =>
        new (string, IReadOnlyList<Routine>)[] { ("", [.. all.Where(r => r.On)]), ("Paused", [.. all.Where(r => !r.On && !r.Finished)]), ("Finished", [.. all.Where(r => r.Finished)]) }.Where(g => g.Item2.Count > 0);

    public static readonly IReadOnlyList<Routine> Ideas =
    [
        New("Morning briefing", "Tell me what’s on my calendar today, who has emailed me since yesterday evening and needs an answer, and today’s weather.", "weekdays"),
        New("Evening email", "Look at the email that came today. Tell me who is waiting for an answer from me and what they want, in one line each. Leave out newsletters.", "weekdays", 18),
        New("News on a topic", "Search the web for this week’s most important news about artificial intelligence. Give me the three things that matter, with a link to each.", "chosen", 9, 0, [0]),
        New("Week ahead", "Look at my calendar for the coming week. Tell me the busiest day, anything that overlaps, and what I should prepare.", "chosen", 17, 0, [6]),
    ];
}

public sealed partial class Assistant
{
    public bool HasMail { get; private set; }
    public string MailAddress { get; private set; } = "";
    public string? MailProblem { get; private set; }
    public bool MailBusy { get; private set; }
    public Letters Mail { get; private set; } = Letters.None;
    public Letter? Opened { get; private set; }
    public bool Opening { get; private set; }
    public string? OpenProblem { get; private set; }
    public Draft? Writes { get; private set; }

    public void ConnectMail(string address, string password)
    {
        if (!address.Contains('@') || password.Trim().Length == 0) { MailProblem = "Both are needed: your address and the app password."; Say(Part.Mail); return; }
        (MailBusy, MailProblem) = (true, null);
        brain.Send("mail_connect", new JsonObject { ["address"] = address.Trim(), ["password"] = password });
        Say(Part.Mail);
    }

    public void DisconnectMail() => brain.Send("mail_disconnect");
    public int Unread => Mail.Query.Length == 0 ? Mail.Items.Count(l => l.Unread) : 0;
    public void LoadMail(string query) { Mail = Mail with { Query = query.Trim(), Loading = true, Problem = null }; brain.Send("mail_list", new JsonObject { ["query"] = Mail.Query }); Say(Part.Mail); }
    public void Read(Letter l) { (Opened, Opening, OpenProblem) = (l, true, null); brain.Send("mail_open", new JsonObject { ["id"] = l.Id }); Say(Part.Mail); }
    public void Shut() { Opened = null; Say(Part.Mail); }
    public void Write(Draft? draft) { Writes = draft; Say(Part.Mail); }

    public void SendMail(Draft d)
    {
        if (!d.Ready) return;
        Writes = d with { Sending = true, Problem = null };
        brain.Send("mail_send", new JsonObject { ["to"] = d.To, ["subject"] = d.Subject, ["body"] = d.Body, ["reply_to"] = d.Answers ?? "", ["cc"] = d.Cc, ["bcc"] = d.Bcc, ["files"] = new JsonArray([.. d.Files.Select(f => (JsonNode)f)]) });
        Say(Part.Mail);
    }

    public bool HasSpotify { get; private set; }
    public Track? Track { get; private set; }
    public IReadOnlyList<Song> Songs { get; private set; } = [];
    public IReadOnlyList<Song> Playlists { get; private set; } = [];
    public string SongQuery { get; private set; } = "";
    public bool Seeking { get; private set; }
    public string? MusicProblem { get; private set; }

    public const string SpotifyBack = "http://127.0.0.1:8765/callback";
    public string SpotifyId => prefs.Text("spotifyId");
    public bool SpotifyOpen { get; private set; }
    public string? SpotifyProblem { get; private set; }
    public Action? AsksSpotify { get; set; }

    public void ConnectSpotify()
    {
        SpotifyOpen = true;
        Say(Part.Music);
        if (SpotifyId.Length > 0) brain.Send("spotify_connect", new JsonObject { ["client"] = SpotifyId }); else AsksSpotify?.Invoke();
    }

    public void ConnectSpotify(string id)
    {
        id = id.Trim();
        SpotifyProblem = id.Length == 32 && id.All(char.IsAsciiHexDigitLower) ? null : "That isn’t a Client ID. It’s 32 letters and numbers, on your app’s page.";
        if (SpotifyProblem is null) { prefs.Set("spotifyId", id); brain.Send("spotify_connect", new JsonObject { ["client"] = id }); }
        Say(Part.Music);
    }

    public void CloseSpotify() { (SpotifyOpen, SpotifyProblem) = (false, null); Say(Part.Music); }
    public void DisconnectSpotify() => brain.Send("spotify_disconnect");
    public void Music(string action, double value = 0) => brain.Send("music", new JsonObject { ["action"] = action, ["value"] = value });
    public void Play(Song s) => brain.Send("play", new JsonObject { ["uri"] = s.Uri });
    public void Queue(Song s) => brain.Send("queue", new JsonObject { ["uri"] = s.Uri });
    public void FindSongs(string query) { SongQuery = query.Trim(); Songs = SongQuery.Length == 0 ? [] : Songs; Seeking = SongQuery.Length > 0; brain.Send("music_find", new JsonObject { ["query"] = SongQuery, ["kind"] = "track" }); Say(Part.Music); }

    public IReadOnlyList<Routine> Routines { get; private set; } = [];
    public Routine? Editing { get; private set; }
    public bool Drafting { get; private set; }
    public string? RoutineProblem { get; private set; }
    private int drafts;
    private string savingAs = "";

    public void AskRoutines() => brain.Send("routines");
    public void Edit(Routine? r) { (Editing, RoutineProblem) = (r, null); Say(Part.Routines); }
    public void DraftRoutine(string words) { if (words.Trim().Length == 0) return; (Drafting, RoutineProblem) = (true, null); brain.Send("routine_draft", new JsonObject { ["text"] = words.Trim(), ["n"] = ++drafts }); var n = drafts; later(TimeSpan.FromSeconds(60), () => { if (Drafting && drafts == n) { (Drafting, RoutineProblem) = (false, "That took too long. Try again."); Say(Part.Routines); } }); Say(Part.Routines); }
    public void Save(Routine r) { savingAs = Guid.NewGuid().ToString(); Editing = r; brain.Send("routine_save", new JsonObject { ["routine"] = r.Sent(), ["n"] = savingAs }); }
    public void Turn(Routine r, bool on) => brain.Send("routine_turn", new JsonObject { ["id"] = r.Id, ["on"] = on });
    public void Remove(Routine r) => brain.Send("routine_remove", new JsonObject { ["id"] = r.Id });
    public void Run(Routine r) => brain.Send("routine_run", new JsonObject { ["id"] = r.Id });
    public void Saw(Routine r) => brain.Send("routine_seen", new JsonObject { ["id"] = r.Id });
    public void TalkAbout(Routine r, RoutineRun run) => brain.Send("routine_talk", new JsonObject { ["id"] = r.Id, ["at"] = run.Stamp });

    private void AddAccounts(JsonObject config)
    {
        if (safe is null) return;
        (config["mail_address"], config["mail_password"], config["spotify_token"]) = (prefs.Text("mailAddress"), safe.Read("mail"), safe.Read("spotify"));
        MailAddress = prefs.Text("mailAddress");
        if (SpotifyId.Length > 0) config["spotify_client_id"] = SpotifyId;
        (config["google_key"], config["google_address"]) = (Google?.Lock ?? "", Google?.Address ?? "");
        HasMail = Google is not null || MailAddress.Length > 0 && safe.Read("mail").Length > 0;
        if (Google is { Address.Length: > 0 }) MailAddress = Google.Address;
        HasSpotify = safe.Read("spotify").Length > 0;
    }

    private void Afresh()
    {
        (Drafting, Seeking, MailBusy, savingAs, savingSkill) = (false, false, false, "", false);
        if (Writes is { Sending: true } w) Writes = w with { Sending = false, Problem = "Eevee started again, so it may not have been sent. Look in Sent before trying again." };
        if (Mail.Loading) { Mail = Mail with { Loading = false }; if (HasMail) LoadMail(Mail.Query); }
        if (Opening && Opened is { } l) Read(l);
        (Reading, readingAs) = (null, "");
        if (Backup is BackupState.Busy) Backup = new BackupState.Failed("Eevee restarted before it was done. Try again.");
    }

    private bool FromLists(JsonObject e)
    {
        switch (e.Text("type"))
        {
            case "mail":
                (MailBusy, MailProblem) = (false, e.Text("problem") is { Length: > 0 } p ? p : null);
                if (MailProblem is null)
                {
                    safe?.Write("mail", e.Text("password"));
                    prefs.Set("mailAddress", e.Text("address"));
                    (HasMail, MailAddress) = (e.Yes("connected"), e.Text("address"));
                    (Mail, Opened, Writes) = (Letters.None, null, null);
                }
                Say(Part.Mail);
                return true;
            case "mail_list":
                if (e.Text("query") != Mail.Query) return true;
                Mail = new(Mail.Query, [.. e.Objects("items").Select(Letter.Of).OfType<Letter>()], false, e.Text("problem") is { Length: > 0 } why ? why : null);
                Say(Part.Mail);
                return true;
            case "mail_letter":
                var letter = e.Inside("letter") is { } l ? Letter.Of(l) : null;
                if ((letter?.Id ?? e.Text("id")) != Opened?.Id) return true;
                (Opening, OpenProblem) = (false, e.Text("problem") is { Length: > 0 } no ? no : null);
                if (letter is not null) { Opened = letter; Mail = Mail with { Items = [.. Mail.Items.Select(m => m.Id == letter.Id ? m with { Unread = false } : m)] }; }
                Say(Part.Mail);
                return true;
            case "mail_sent":
                if (e.Yes("ok")) { Writes = null; Mention(e.Text("note") is { Length: > 0 } n ? n : "Sent."); } else if (Writes is { } w) Writes = w with { Sending = false, Problem = e.Text("note") };
                Say(Part.Mail);
                return true;
            case "spotify":
                safe?.Write("spotify", e.Text("token"));
                HasSpotify = e.Yes("connected");
                if (HasSpotify) (SpotifyOpen, SpotifyProblem) = (false, null);
                if (HasSpotify) { MusicProblem = null; brain.Send("music_find", new JsonObject { ["query"] = "" }); Music("refresh"); } else (Songs, Playlists, Track) = ([], [], null);
                Say(Part.Music);
                return true;
            case "now_playing": Track = Eevee.Track.Of(e.Inside("track"), Now()); Say(Part.Music); return true;
            case "music_found":
                var songs = e.Objects("items").Select(Song.Of).OfType<Song>().ToList();
                if (e.Text("query").Length == 0) Playlists = songs; else if (e.Text("query") != SongQuery) return true; else (Songs, Seeking) = (songs, false);
                MusicProblem = e.Text("problem") is { Length: > 0 } m ? m : null;
                Say(Part.Music);
                return true;
            case "routines":
                Routines = [.. e.Objects("items").Select(Routine.Of).OfType<Routine>()];
                if (!e.Has("unsaved") || e.Text("unsaved") == savingAs)
                {
                    RoutineProblem = e.Text("problem") is { Length: > 0 } r ? r : null;
                    if (savingAs.Length > 0 && e.Text("saved") == savingAs) (Editing, savingAs) = (null, "");
                }
                Say(Part.Routines);
                return true;
            case "routine_drafted":
                if (!Drafting || (e.Whole("n") ?? drafts) != drafts) return true;
                Drafting = false;
                if (e.Inside("routine") is { } made && Routine.Of(made) is { } draft) Editing = draft; else RoutineProblem = e.Text("problem");
                Say(Part.Routines);
                return true;
            case "routine_talk": if (e.Whole("talk") is int talk) Go(new Place.Past(talk)); return true;
        }
        return false;
    }
}
