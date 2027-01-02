using System.Net;
using System.Net.Sockets;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Eevee;

public abstract record Verdict
{
    public sealed record Go : Verdict;
    public sealed record Ask(string Label) : Verdict;
    public sealed record Unsure : Verdict;
    public sealed record No(string Why) : Verdict;
}

public sealed record Thing(string Kind, string Label = "", string Words = "", string Raw = "", string To = "", bool Submits = false, bool Post = false, bool Form = false, bool Search = false, bool Secret = false, bool Locked = false, bool Found = false)
{
    public static Thing Of(JsonObject? d) => d is null ? new("gone") : new(d.Text("kind"), d.Text("label"), d.Text("words"), d.Text("raw"), d.Text("to"), d.Yes("submits"), d.Yes("post"), d.Yes("form"), d.Yes("search"), d.Yes("secret"), d.Yes("locked"), d.Yes("found"));
}

public static partial class Rules
{
    [GeneratedRegex(@"\b(reply|comment|follow|unfollow|proceed|bid|get it now|upgrade|join|rsvp|vote|apply|claim|start (your |my |the )?(free )?trial|pledge|tip|invite|enrol|enroll|register|renew|redeem|hire|rent|like|repost|place|deactivate|close (your |my |the |this )?account|revoke|leave (the |this )?(group|team|channel|chat|server|organi[sz]ation)|unfriend|terminate|end (your |my |the )?(subscription|membership|plan|trial|session)|destroy|disconnect|ban|kick)\b|^\W*yes\b", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)] private static partial Regex Sends();
    [GeneratedRegex(@"\b(kauf\w*|bestell\w*|bezahl\w*|absenden|senden|lösch\w*|kündig\w*|abonn\w+|bestätig\w*|buchen|comprar?|pagar?|enviar|publicar|eliminar|borrar|confirmar|suscrib\w+|reservar|achet\w+|payer|envoyer|publier|supprimer|commander|réserver|acquist\w+|pagare|invia|cancella|cancellare|prenota|excluir|apagar|finalizar|kopen|betalen|versturen|verwijderen)\b|खरीद|भुगतान|भेज|हटा|வாங்|செலுத்|அனுப்|நீக்|購入|注文|送信|削除|购买|支付|发送|删除|구매|결제|보내기|삭제|купить|оплат|отправ|удал|شراء|دفع|إرسال|حذف", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)] private static partial Regex Abroad();
    [GeneratedRegex(@"\b(follow|unfollow|bid|upgrade|renew|redeem|claim|vote|rsvp|deactivate|close (your |my |the |this )?account|revoke|leave (the |this )?(group|team|channel|chat|server|organi[sz]ation)|unfriend|terminate|end (your |my |the )?(subscription|membership|plan|trial|session)|destroy|disconnect|ban|kick)\b", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)] private static partial Regex Linked();
    [GeneratedRegex(@"\b(your|my|account|now|here|today)\b", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)] private static partial Regex Personal();
    [GeneratedRegex(@"[/?&=](buy|order|checkout|pay|payment|purchase|delete|remove|unsubscribe|confirm|logout|signout|cancel|subscribe|transfer)(?=[/?&=]|$)", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)] private static partial Regex Acts();
    [GeneratedRegex(@"\b(continue|next|go|go on|finish|done|ok|okay|yes|save|start|create|add|update|change)\b", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)] private static partial Regex Onward();
    [GeneratedRegex(@"\b(send|submit|post|publish|share|buy|pay|purchase|order|checkout|check out|subscribe|book|reserve|confirm|delete|remove|erase|trash|bin|discard|empty|sign|transfer|donate|accept|agree|allow|install|uninstall|reset|log ?out|sign ?out|unsubscribe|block|report|call|dial|tweet|forward|withdraw|deposit|approve|authori[sz]e|merge|deploy|clear|don.?t save|replace|overwrite|quit)\b", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)] private static partial Regex SeriousWords();
    [GeneratedRegex("([a-z])([A-Z])")] private static partial Regex Joined();

    private static readonly string[] Inner = [".local", ".localhost", ".localdomain", ".internal", ".intranet", ".lan", ".home", ".corp", ".private", ".arpa", ".test", ".invalid"];
    private static readonly string[] Homes = ["fritz.box", "routerlogin.net", "routerlogin.com", "tplinkwifi.net", "tplinklogin.net", "mywifiext.net", "asusrouter.com", "orbilogin.com", "nip.io", "sslip.io", "localtest.me", "lvh.me"];

    public static Func<string, bool> Spelled { get; set; } = _ => false;

    public static bool Openable(string address) => Uri.TryCreate(address, UriKind.Absolute, out var u) && Openable(u);

    public static bool Openable(Uri url)
    {
        if (url.Scheme is not ("http" or "https") || url.UserInfo.Length > 0 || url.OriginalString.Contains('@') && url.OriginalString.Split('/', 4) is { Length: > 2 } p && p[2].Contains('@')) return false;
        var host = url.Host.ToLowerInvariant().TrimEnd('.');
        if (host.Length == 0 || host.StartsWith('[') || host.Contains(':') || !host.Contains('.')) return false;
        if (Inner.Concat(Homes.Select(h => "." + h)).Any(("." + host).EndsWith)) return false;
        return !IPAddress.TryParse(host, out var ip) || host.Split('.').Length == 4 && !Inside(ip.GetAddressBytes());
    }

    public static bool Inside(byte[] b)
    {
        if (b.Length == 16)
        {
            if (b[..10].All(x => x == 0) && b[10] == b[11] && b[10] is 0 or 0xff) return b[10] == 0 && b[12..15].All(x => x == 0) || Inside(b[12..]);
            if (b[0] == 0 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b) return Inside(b[12..]);
            if (b[0] == 0x20 && b[1] == 0x02) return Inside(b[2..6]);
            return (b[0] & 0xfe) == 0xfc || b[0] == 0xfe && (b[1] & 0xc0) is 0x80 or 0xc0 || b[0] == 0xff;
        }
        if (b.Length != 4) return true;
        return b[0] is 0 or 10 or 127 or >= 224 || b[0] == 169 && b[1] == 254 || b[0] == 172 && b[1] is >= 16 and <= 31 || b[0] == 192 && b[1] == 168 || b[0] == 100 && b[1] is >= 64 and <= 127;
    }

    public static async Task<bool> LeadsInside(string host)
    {
        try { return (await Dns.GetHostAddressesAsync(host)).Any(a => Inside(a.GetAddressBytes())); } catch (Exception e) when (e is SocketException or ArgumentException) { return false; }
    }

    public static string Search(string words) => "https://duckduckgo.com/?q=" + Uri.EscapeDataString(words);

    public static bool Serious(string label) => SeriousWords().IsMatch(Joined().Replace(label, "$1 $2").Replace('_', ' ').Replace('-', ' '));

    public static bool Familiar(string text)
    {
        var words = Regex.Split(text, @"[^\p{L}]+").Where(w => w.Length > 1).ToList();
        return words.Count == 0 || words.Take(12).Where(w => w.All(char.IsAscii)).Any(w => Spelled(w) || Spelled(w.ToLowerInvariant()));
    }

    public static Verdict Click(Thing t)
    {
        if (t.Kind == "gone") return new Verdict.No("That isn’t on the page any more. Read the page again.");
        if (t.Secret && (t.Submits || t.Kind == "button")) return new Verdict.No("This form has a password or card in it, so only the user can send it. Use hand_over.");
        var (words, name) = (t.Words.Length == 0 ? t.Label : t.Words, t.Label.Length == 0 ? "a button without a name" : t.Label);
        if (t.Kind == "link" && t.Found) return new Verdict.Go();
        if (t.Kind == "link" && t.To.Length > 0)
        {
            var said = t.Label.Split(' ', StringSplitOptions.RemoveEmptyEntries);
            var far = said.Length > 7;
            var asks = !far && (Abroad().IsMatch(words) || Linked().IsMatch(words) || Acts().IsMatch(t.To) && (Onward().IsMatch(words) || Personal().IsMatch(words)))
                || Serious(far ? string.Join(' ', said[..3]) : words) || far && (Acts().IsMatch(t.To) || Serious(words) && Personal().IsMatch(words));
            return asks ? new Verdict.Ask(name) : new Verdict.Go();
        }
        if (Serious(words) || Sends().IsMatch(words) || Abroad().IsMatch(words)) return new Verdict.Ask(name);
        if (t.Submits && (t.Post || !t.Search)) return new Verdict.Ask(t.Label.Length == 0 ? "Send this form" : t.Label);
        if (t.Kind is "check" or "list" or "box" or "link") return new Verdict.Go();
        return t.Label.Length == 0 || t.Form && !t.Search && Onward().IsMatch(words) || !Familiar(words) ? new Verdict.Ask(name) : new Verdict.Go();
    }

    public static Verdict Fill(Thing t, bool enter)
    {
        if (t.Kind == "gone") return new Verdict.No("That isn’t on the page any more. Read the page again.");
        if (t.Secret) return new Verdict.No("Only the user types passwords, codes and card details. Use hand_over.");
        if (t.Kind != "box") return new Verdict.No("Nothing can be typed there.");
        if (enter && t.Locked) return new Verdict.No("Return would send a form with a password or card in it, so only the user can. Use hand_over.");
        return !enter || t.Search && !t.Post ? new Verdict.Go() : new Verdict.Ask($"Return in {(t.Label.Length == 0 ? "this box" : $"“{t.Label}”")}");
    }
}
