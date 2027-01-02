using System.Text.RegularExpressions;

namespace Eevee;

public abstract record Piece
{
    public sealed record Head(string Text) : Piece;
    public sealed record Said(string Text) : Piece;
    public sealed record Point(string Mark, string Text, int Depth) : Piece;
    public sealed record Quote(string Text) : Piece;
    public sealed record Code(string Text) : Piece;
    public sealed record Grid(IReadOnlyList<string> Columns, IReadOnlyList<IReadOnlyList<string>> Rows) : Piece;
    public sealed record Line : Piece;
}

public enum Tone { Plain, Bold, Lean, Code, Link }

public readonly record struct Run(string Text, Tone Tone, string Address = "");

public static partial class Words
{
    [GeneratedRegex(@"^#{1,6}\s+(.+)$")] private static partial Regex Head { get; }
    [GeneratedRegex(@"^[-*•]\s+(.+)$")] private static partial Regex Dot { get; }
    [GeneratedRegex(@"^(\d{1,3})[.)]\s+(.+)$")] private static partial Regex Number { get; }
    [GeneratedRegex(@"^(-{3,}|\*{3,}|_{3,})$")] private static partial Regex Rule { get; }
    [GeneratedRegex(@"`(?<mono>(?>[^`\n]{1,2000}))`|\*\*(?<bold>(?>[^*\n]{1,2000}))\*\*|(?<![\w*])\*(?<lean>(?>[^*\n]{1,2000}))\*(?![\w*])|(?<![\w_])_(?<lean>(?>[^_\n]{1,2000}))_(?![\w_])|!?\[(?<name>(?>[^\[\]\n]{0,300}))\]\((?<to>(?>[^()\s]{1,2000}))\)|<(?<bare>https://(?>[^<>\s]{1,2000}))>")] private static partial Regex Mark { get; }
    [GeneratedRegex(@"^https://[^\s/@]+(/\S*)?(\?\S*)?$")] private static partial Regex Web { get; }

    public static bool IsWeb(string address) => Web.IsMatch(address) && Uri.TryCreate(address, UriKind.Absolute, out var url) && url.Scheme == "https" && url.UserInfo.Length == 0;

    public static IReadOnlyList<Piece> Pieces(string text)
    {
        List<Piece> made = [];
        List<string> said = [];
        void Close() { if (said.Count > 0) { made.Add(new Piece.Said(string.Join('\n', said))); said.Clear(); } }
        static string[] Cells(string row) => [.. row.Trim().Trim('|').Split('|').Select(c => c.Trim())];
        static bool Under(string line) => line.Contains('-') && line.All(c => " \t:|-".Contains(c));
        var lines = text.Replace("\r\n", "\n").Split('\n');
        for (var i = 0; i < lines.Length; i++)
        {
            var line = lines[i].Trim();
            var depth = Math.Min(3, lines[i].TakeWhile(c => c is ' ' or '\t').Sum(c => c == '\t' ? 4 : 1) / 2);
            if (line.Length == 0) Close();
            else if (line.StartsWith("```", StringComparison.Ordinal))
            {
                Close();
                List<string> code = [];
                while (++i < lines.Length && !lines[i].TrimStart().StartsWith("```", StringComparison.Ordinal)) code.Add(lines[i]);
                made.Add(new Piece.Code(string.Join('\n', code)));
            }
            else if (line[0] == '|' && i + 1 < lines.Length && Under(lines[i + 1]))
            {
                Close();
                var columns = Cells(line);
                List<IReadOnlyList<string>> rows = [];
                for (i++; i + 1 < lines.Length && lines[i + 1].TrimStart().StartsWith('|'); i++) { var row = Cells(lines[i + 1]); rows.Add([.. columns.Select((_, n) => n < row.Length ? row[n] : "")]); }
                made.Add(new Piece.Grid(columns, rows));
            }
            else if (Rule.IsMatch(line)) { Close(); made.Add(new Piece.Line()); }
            else if (Head.Match(line) is { Success: true } h) { Close(); made.Add(new Piece.Head(h.Groups[1].Value)); }
            else if (Dot.Match(line) is { Success: true } d) { Close(); made.Add(new Piece.Point("•", d.Groups[1].Value, depth)); }
            else if (Number.Match(line) is { Success: true } n) { Close(); made.Add(new Piece.Point(n.Groups[1].Value + ".", n.Groups[2].Value, depth)); }
            else if (line[0] == '>') { Close(); made.Add(new Piece.Quote(line[1..].Trim())); }
            else said.Add(line);
        }
        Close();
        return made;
    }

    public static IReadOnlyList<Run> Inline(string text)
    {
        List<Run> made = [];
        void Add(string part, Tone tone = Tone.Plain, string address = "") { if (part.Length > 0) made.Add(new Run(part, tone, address)); }
        var at = 0;
        foreach (Match m in Mark.Matches(text))
        {
            Add(text[at..m.Index]);
            at = m.Index + m.Length;
            if (m.Groups["mono"].Success) Add(m.Groups["mono"].Value, Tone.Code);
            else if (m.Groups["bold"].Success) Add(m.Groups["bold"].Value, Tone.Bold);
            else if (m.Groups["lean"].Success) Add(m.Groups["lean"].Value, Tone.Lean);
            else
            {
                var to = m.Groups["bare"].Success ? m.Groups["bare"].Value : m.Groups["to"].Value;
                var shown = m.Groups["name"].Value is { Length: > 0 } name ? name : to.StartsWith("https://", StringComparison.Ordinal) ? to[8..] : to;
                if (IsWeb(to)) Add(shown, Tone.Link, to); else Add(shown);
            }
        }
        Add(text[at..]);
        return made;
    }

    [GeneratedRegex(@"!?\[([^\[\]]*)\]\([^)]*\)", RegexOptions.NonBacktracking)] private static partial Regex Link { get; }
    [GeneratedRegex(@"<https?://([^/<>\s]+)[^<>\s]*>", RegexOptions.NonBacktracking)] private static partial Regex Angle { get; }
    [GeneratedRegex(@"^[ \t]*\[[^\]\n]+\]:\s*<?(?:[A-Za-z][A-Za-z0-9+.\-]{0,30}://|//|www\.|mailto:).*$", RegexOptions.Multiline | RegexOptions.NonBacktracking)] private static partial Regex Note { get; }
    [GeneratedRegex(@"[A-Za-z][A-Za-z0-9+.\-]{0,30}://([^\s/<>()\[\]""'`]*)[^\s<>()\[\]""'`]*", RegexOptions.NonBacktracking)] private static partial Regex Bare { get; }

    public static string Unlinked(string text)
    {
        var end = text.LastIndexOf(')') + 1;
        return Bare.Replace(Note.Replace(Angle.Replace(Link.Replace(text[..end], "$1") + text[end..], "$1"), ""), "$1");
    }
}
