using System.Globalization;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Eevee;

public enum Phase { Asleep, Listening, Thinking, Working, Speaking }

public abstract record What
{
    public sealed record Mine(string Text) : What;
    public sealed record Eevee(string Text) : What;
    public sealed record Shows(string Card) : What;
    public sealed record Given(IReadOnlyList<string> Paths) : What;
    public sealed record Failed(string Why, Service? Credit) : What;
}

public sealed record Moment(int Id, What What, bool Old = false);

public sealed record Card(string Id, string Kind, JsonObject Data)
{
    public bool Waits => Kind == "approval" && Data.Text("status") is ("" or "waiting");
    public bool Looked => Kind is "show" or "widget" or "browse" or "letter" or "email";
    public static Card? Of(JsonObject e) => e.Text("id") is { Length: > 0 } id && e.Text("kind") is { Length: > 0 } kind ? new Card(id, kind, e.Inside("data") ?? []) : null;
}

public sealed record Talk(int Id, string Title, DateTimeOffset Started, bool Pinned)
{
    public static Talk? Of(JsonObject d) => d.Whole("id") is int id
        ? new Talk(id, d.Text("title") is { Length: > 0 } t ? t : "Chat", DateTimeOffset.FromUnixTimeMilliseconds((long)(Math.Clamp(d.Number("started") ?? 0, 0, 4e9) * 1000)), d.Yes("pinned")) : null;

    public static IReadOnlyList<Talk> Joined(IReadOnlyList<Talk> old, IReadOnlyList<Talk> newest, bool more)
    {
        var have = newest.Select(t => t.Id).ToHashSet();
        var at = newest.Count == 0 ? -1 : old.ToList().FindIndex(t => t.Id == newest[^1].Id);
        return !more || at < 0 || !old.Take(at).All(t => have.Contains(t.Id)) ? newest : [.. newest, .. old.Skip(at + 1).Where(t => !have.Contains(t.Id))];
    }

    private static readonly string[] Names = ["Pinned", "Today", "Yesterday", "Last 7 days", "Last 30 days", "Older"];

    public static IReadOnlyList<(string Name, IReadOnlyList<Talk> Talks)> Grouped(IEnumerable<Talk> talks, DateOnly today) =>
        [.. talks.GroupBy(t => t.Pinned ? 0 : (today.DayNumber - DateOnly.FromDateTime(t.Started.LocalDateTime).DayNumber) switch { <= 0 => 1, 1 => 2, < 7 => 3, < 30 => 4, _ => 5 })
            .OrderBy(g => g.Key).Select(g => (Names[g.Key], (IReadOnlyList<Talk>)[.. g]))];
}

public sealed partial record Model(string Id, string Name, string About, int? Room, bool Weighs)
{
    public static readonly IReadOnlyList<(string Id, string Name)> Efforts = [("low", "Low"), ("medium", "Medium"), ("high", "High")];
    private static readonly string[] NotForTalking = ["embed", "whisper", "guard", "tts", "dall-e", "image", "sora", "realtime", "transcribe", "moderation", "audio", "davinci", "babbage", "imagen", "veo", "lyria"];
    private static readonly HashSet<string> Loud = ["gpt", "oss", "vl", "ai", "glm"];

    [GeneratedRegex(@"claude-(?:[a-z]{1,20}-)?(\d{1,2})(?:[-.](\d{1,2}))?(?!\d)")] private static partial Regex Dated { get; }
    [GeneratedRegex(@"(?:^|/)(?:gpt-(?:[5-9]|\d\d)|o\d|gpt-oss|gemini-(?:2\.5|[3-9]|\d\d))")] private static partial Regex Thinks { get; }

    public static bool IsOlder(string id) => Dated.Match(id) is { Success: true } m && int.Parse(m.Groups[1].Value, CultureInfo.InvariantCulture) is var big
        && (big < 4 || big == 4 && (m.Groups[2].Success ? int.Parse(m.Groups[2].Value, CultureInfo.InvariantCulture) : 0) < 6);

    public static bool CanWeigh(string id) => id.Contains("claude-", StringComparison.Ordinal) ? !IsOlder(id) : Thinks.IsMatch(id);

    public static string Short(string id)
    {
        var parts = id[(id.LastIndexOf('/') + 1)..].Split(':')[0].Split(['-', '_', ' '], StringSplitOptions.RemoveEmptyEntries).ToList();
        if (parts.Count > 1 && parts[0].Equals("claude", StringComparison.OrdinalIgnoreCase)) parts.RemoveAt(0);
        if (parts.Count > 0 && parts[^1].Length == 8 && parts[^1].All(char.IsAsciiDigit)) parts.RemoveAt(parts.Count - 1);
        static bool Few(string p) => p.Length <= 2 && p.All(char.IsAsciiDigit);
        List<string> said = [];
        foreach (var p in parts)
        {
            if (Few(p) && said.Count > 0 && Few(said[^1])) { said[^1] += "." + p; continue; }
            said.Add(Loud.Contains(p.ToLowerInvariant()) || p.Length > 1 && p[^1] == 'b' && p[..^1].All(char.IsAsciiDigit) ? p.ToUpperInvariant() : char.ToUpperInvariant(p[0]) + p[1..]);
        }
        if (said.Count > 1 && said[0] == "GPT" && char.IsAsciiDigit(said[1][0])) { said[0] = "GPT-" + said[1]; said.RemoveAt(1); }
        return string.Join(' ', said);
    }

    public static string Size(int n) => n >= 950_000 ? (n / 1e6).ToString("0.#", CultureInfo.InvariantCulture) + "M" : n >= 1000 ? $"{Math.Round(n / 1000.0)}K" : $"{n}";

    private static string Price(JsonObject? p)
    {
        if (p is null || !double.TryParse(p.Text("prompt"), NumberStyles.Float, CultureInfo.InvariantCulture, out var read) || !double.TryParse(p.Text("completion"), NumberStyles.Float, CultureInfo.InvariantCulture, out var written) || read < 0) return "";
        static string Dollars(double d) => "$" + (d * 1e6).ToString("0.##", CultureInfo.InvariantCulture);
        return read == 0 && written == 0 ? "Free" : $"{Dollars(read)} in, {Dollars(written)} out";
    }

    public static IReadOnlyList<Model> Read(string json)
    {
        if (Json.Read(json) is not { } given) return [];
        List<Model> found = [];
        foreach (var m in given.Has("data") ? given.Objects("data") : given.Objects("models"))
        {
            var raw = m.Text("id") is { Length: > 0 } i ? i : m.Text("slug");
            if (raw.Length == 0 || m.Text("visibility") is not ("" or "list") || raw.Contains(":batch", StringComparison.Ordinal) || NotForTalking.Any(n => raw.Contains(n, StringComparison.OrdinalIgnoreCase))) continue;
            var can = m.Has("supported_parameters") ? m.Texts("supported_parameters") : null;
            if (can is not null && !can.Contains("tools")) continue;
            var id = raw.StartsWith("models/", StringComparison.Ordinal) ? raw[7..] : raw;
            var effort = m.Inside("capabilities")?.Inside("effort");
            var weighs = effort?.Has("supported") == true ? effort.Yes("supported") : can is not null ? can.Contains("reasoning") && !IsOlder(id) : CanWeigh(id);
            var name = new[] { m.Text("name"), m.Text("display_name"), id }.First(n => n.Length > 0);
            var room = new[] { "max_input_tokens", "context_length", "context_window" }.Select(m.Whole).FirstOrDefault(n => n > 0) ?? m.Inside("limit")?.Whole("context");
            found.Add(new Model(id, name, Price(m.Inside("pricing")), room, weighs));
        }
        return found;
    }
}

public sealed record Company(Service Service, IReadOnlyList<Model> Models, bool Failed = false);

public sealed record Chosen(string Company = "", string Model = "", bool Auto = true, string Effort = "low", string FirstCompany = "", string FirstModel = "", string FirstRuns = "", int? Talk = null)
{
    public static Chosen Of(JsonObject d)
    {
        var first = d.Inside("default") ?? [];
        var model = first.Text("model");
        return new Chosen(d.Text("service"), d.Text("model"), d.Yes("auto"), d.Text("effort") is { Length: > 0 } e ? e : "low", first.Text("service"), model, first.Text("runs") is { Length: > 0 } r ? r : model, d.Whole("talk"));
    }

    public string Label => Eevee.Model.Short(Model) + (Effort != "low" && Eevee.Model.CanWeigh(Model) ? " " + Eevee.Model.Efforts.FirstOrDefault(e => e.Id == Effort).Name : "");
    public Chosen OnNewPage => Talk is null || FirstCompany.Length == 0 || FirstRuns.Length == 0 ? this : this with { Company = FirstCompany, Model = FirstRuns, Auto = FirstModel.Length == 0, Talk = null };
}
