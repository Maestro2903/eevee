using System.Globalization;
using System.Text.RegularExpressions;

namespace Eevee;

public sealed class Hold
{
    public enum Act { None, Start, Finish }
    private const double Long = 0.35;
    private double at;
    public bool On { get; private set; }
    public bool Locked { get; private set; }

    public Act Down(double now)
    {
        if (!On) { (On, Locked, at) = (true, false, now); return Act.Start; }
        if (!Locked) return Act.None;
        On = false;
        return Act.Finish;
    }

    public Act Up(double now)
    {
        if (!On || Locked) return Act.None;
        if (now - at < Long) { Locked = true; return Act.None; }
        On = false;
        return Act.Finish;
    }

    public void End() => On = false;
}

public static partial class Tidy
{
    private const RegexOptions Any = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant;
    [GeneratedRegex(@"(?<![\w'’-])(?:um+|uh+|uhm+|erm+|hmm+|mm+|ah)(?![\w'’-])[,.…]*[ \t]*", Any)] private static partial Regex Fillers();
    [GeneratedRegex(@"(?<![\w'’-])([\w'’]{1,3})(?:[ ,]+\1){2,}(?![\w'’-])", Any)] private static partial Regex Stammers();
    [GeneratedRegex(@"[ \t]{2,}")] private static partial Regex Wide();
    [GeneratedRegex(@"[ \t]+([,.!?;:])")] private static partial Regex Before();
    [GeneratedRegex(@"[\p{L}'’]{5,}")] private static partial Regex Longer();

    private static readonly HashSet<string> Terminals = new(["windowsterminal", "cmd", "powershell", "pwsh", "conhost", "openconsole", "wezterm-gui", "alacritty", "hyper", "tabby", "mintty", "putty", "warp", "kitty", "ghostty"], StringComparer.OrdinalIgnoreCase);
    public static bool RunsLines(string process) => Terminals.Contains(process);

    public static string Light(string said, IReadOnlyList<(string Heard, string Meant)>? words = null, Func<string, bool>? isWord = null)
    {
        var text = Stammers().Replace(Fillers().Replace(said, ""), "$1");
        foreach (var (heard, meant) in words ?? [])
            if (heard.Length > 0 && meant.Length > 0) text = Regex.Replace(text, @"(?<![\w'’-])" + Regex.Escape(heard) + @"(?![\w'’-])", _ => meant, Any);
        text = Named(text, [.. (words ?? []).Select(w => w.Meant)], isWord ?? (_ => true));
        text = Before().Replace(Wide().Replace(text, " "), "$1").Trim().TrimStart(',', ';', ':', ' ', '\t');
        return text.Length > 0 && char.IsLower(text[0]) && said.Trim() is { Length: > 0 } was && char.IsUpper(was[0]) ? char.ToUpper(text[0], CultureInfo.CurrentCulture) + text[1..] : text;
    }

    private static string Named(string text, string[] all, Func<string, bool> isWord)
    {
        var names = all.Where(n => n.Length >= 5 && !n.Contains(' ')).ToList();
        if (names.Count == 0) return text;
        return Longer().Replace(text, found =>
        {
            var heard = found.Value;
            if (names.Any(n => string.Compare(n, heard, CultureInfo.InvariantCulture, CompareOptions.IgnoreCase | CompareOptions.IgnoreNonSpace) == 0) || isWord(heard)) return heard;
            var (close, apart) = names.Select(n => (n, Apart(heard.ToLowerInvariant(), n.ToLowerInvariant()))).MinBy(n => n.Item2);
            return apart * 4 <= close.Length && char.ToLowerInvariant(close[0]) == char.ToLowerInvariant(heard[0]) ? close : heard;
        });
    }

    public static int Apart(string a, string b)
    {
        var row = Enumerable.Range(0, b.Length + 1).ToArray();
        for (var i = 0; i < a.Length; i++)
        {
            var before = row[0];
            row[0] = i + 1;
            for (var j = 0; j < b.Length; j++) (before, row[j + 1]) = (row[j + 1], Math.Min(Math.Min(row[j + 1] + 1, row[j] + 1), before + (a[i] == b[j] ? 0 : 1)));
        }
        return row[b.Length];
    }

    public static string Fitted(string text, char? before, bool oneLine)
    {
        if (oneLine) text = string.Join(' ', text.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries));
        return before is not { } c || char.IsWhiteSpace(c) || "([{“‘\"'/@#-—".Contains(c) || text.Length == 0 || ",.!?;:)".Contains(text[0]) ? text : " " + text;
    }
}
