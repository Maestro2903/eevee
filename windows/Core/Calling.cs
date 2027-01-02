using System.Text.RegularExpressions;

namespace Eevee;

public enum Call { No, Maybe, Yes }

public static partial class Calling
{
    private static HashSet<string> Set(string words) => [.. words.Split(' ')];
    private static readonly HashSet<string> Names = Set("eevee evie evee evy evvie yvie evi haevie");
    private static readonly HashSet<string> Near = Set("ivy eve ev eva evey eevi tv ee heavy evil v");
    private static readonly HashSet<string> Openers = Set("hey hay hi ok okay hello and so yeah no yes um uh oh");
    private static readonly HashSet<string> Orders = Set("play pause close open quit show send call search find turn switch remind remember write message reply unlock lock set add start resume skip");
    private static readonly HashSet<string> Alone = Set("heavy haley hailey hayley amy av ev iv ivy eve ive highway");
    private static readonly HashSet<string> Clipped = Set("ev av iv pv ive okv");
    private static readonly HashSet<string> Commands = Set("play pause stop close open quit check show tell send call search find what whats who when where how why can could would will please do did does is are turn set switch switched change read write message reply unsend remind remember start resume next skip circle point draw look take give get put add make unlock lock let");
    private static readonly HashSet<string> Greetings = Set("hey hay hi ok okay hello");

    [GeneratedRegex(@"\p{L}+")] private static partial Regex Word();
    private static List<string> Split(string text) => [.. Word().Matches(text.ToLowerInvariant()).Select(m => m.Value)];

    public static Call Hears(string text)
    {
        var words = Split(text);
        var doubtful = false;
        for (var i = 0; i < words.Count; i++)
        {
            var two = i + 1 < words.Count ? words[i] + words[i + 1] : "";
            var many = Names.Contains(words[i]) ? 1 : two is "eevee" or "evee" or "ev" && words[i] is "ee" or "e" ? 2 : 0;
            if (many == 0) continue;
            var (before, after) = (words[..i], words[(i + many)..]);
            if (before.Count <= 2 && (after.Count == 0 || before.All(Openers.Contains)) || (after.Count > 0 ? Commands.Contains(after[0]) : before.Count == 0 || Commands.Contains(before[0]))) return Call.Yes;
            doubtful = true;
        }
        if (doubtful || words.Count > 1 && words[0] is "hey" or "hay" && Orders.Contains(words[1])) return Call.Maybe;
        for (var i = 0; i + 1 < words.Count; i++) if (Greetings.Contains(words[i]) && Near.Contains(words[i + 1])) return Call.Maybe;
        var rest = words.SkipWhile(Greetings.Contains).ToList();
        for (var taken = 1; taken <= 2; taken++) if (rest.Count > taken && Clipped.Contains(string.Concat(rest.Take(taken))) && Commands.Contains(rest[taken])) return Call.Maybe;
        return IsAlone(words) ? Call.Maybe : Call.No;
    }

    private static bool IsAlone(List<string> words) => words.Count == 1 && Alone.Contains(words[0]) || words.Count == 2 && string.Concat(words) is "av" or "ev" or "iv" or "ive";

    public static bool Single(string text) => IsAlone(Split(text));

    public static bool Hints(string text)
    {
        var words = Split(text);
        if (words.Count is < 1 or > 2) return false;
        if (IsAlone(words)) return true;
        if (words.Count == 1) return words[0] is "hey" or "hay" || Names.Contains(words[0]) || Near.Contains(words[0]);
        return Hears(text) != Call.No || Greetings.Contains(words[0]) && (words[1].StartsWith('e') || words[1].StartsWith("iv", StringComparison.Ordinal));
    }
}
