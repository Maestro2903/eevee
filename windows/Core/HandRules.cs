using System.Text.RegularExpressions;

namespace Eevee;

[Flags] public enum With { None = 0, Ctrl = 1, Alt = 2, Shift = 4, Win = 8 }

public sealed record Control(string Role = "", string Label = "", string Id = "", bool Secret = false, bool Searches = false, bool Page = false, bool Box = false)
{
    public bool Writes => Role is "Edit" or "ComboBox";
    public bool Pages => Role == "Document";
}

public static partial class HandRules
{
    private static readonly HashSet<string> Whole = new(["systemsettings", "control", "cmd", "powershell", "pwsh", "powershell_ise", "windowsterminal", "openconsole", "conhost", "wt", "regedit", "mmc", "taskmgr", "msconfig", "credwiz", "gpedit", "secpol", "certmgr", "certlm", "eventvwr", "services", "diskpart", "diskmgmt", "compmgmt", "perfmon", "resmon", "consent", "logonui", "lsass", "winlogon", "secureassessmentbrowser", "eevee", "wsl", "wslhost", "bash", "mintty", "git-bash", "conemu", "conemu64", "putty", "msra", "mstsc", "securityhealthui", "windowssandbox", "vmconnect", "settings", "windows settings", "applicationframehost", "explorer", "file explorer", "windows explorer", "tabby", "mobaxterm", "anydesk", "teamviewer", "rustdesk", "securecrt", "termius", "kitty_portable", "vncviewer"], StringComparer.OrdinalIgnoreCase);
    private static readonly string[] Partly = ["1password", "agilebits", "bitwarden", "lastpass", "dashlane", "keepass", "enpass", "protonpass", "proton.pass", "proton pass", "nordpass", "strongbox", "keepersecurity", "keeperpassword", "roboform", "siber", "passwordmanager", "password manager", "authy", "authenticator", "warp", "ghostty", "alacritty", "wezterm", "kitty", "hyper", "terminal", "credential", "immersivecontrolpanel"];
    private static readonly HashSet<string> Writers = new(["notepad", "winword", "wordpad", "onenote", "onenoteim", "notepad++"], StringComparer.OrdinalIgnoreCase);

    [GeneratedRegex("password|passwort|nordpass|proton pass|bitwarden|lastpass|dashlane|strongbox|enpass|keepass|roboform", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)] private static partial Regex Vaults();
    [GeneratedRegex("search|find|filter", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)] private static partial Regex Finds();

    [GeneratedRegex("address|url", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)] private static partial Regex Addresses();
    private static readonly HashSet<string> Browsers = new(["msedge", "chrome", "firefox", "brave", "opera", "vivaldi", "arc", "zen", "librewolf", "duckduckgo"], StringComparer.OrdinalIgnoreCase);

    [GeneratedRegex(@"\b(run|runs|execute|debug|launch|install|uninstall|macro|script)\b", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)] private static partial Regex Runs();
    [GeneratedRegex(@"\A(cancel|close|no|help|back)\z", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)] private static partial Regex Leaves();
    private static bool Starts(Control t) => t.Role is "Button" or "SplitButton" or "MenuItem" or "Hyperlink" && Runs().IsMatch(t.Label);
    public static bool Console(string kind) => kind is "ConsoleWindowClass" or "CASCADIA_HOSTING_WINDOW_CLASS" or "PseudoConsoleWindow" or "VirtualConsoleClass" or "mintty" or "PuTTY";

    private static string Leaf(string path) { var last = path.Split('\\', '/')[^1]; return last.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? last[..^4] : last; }

    public static bool Named(string exe, string about, string wanted)
    {
        bool Ends(string text, string end) => text.EndsWith(end, StringComparison.OrdinalIgnoreCase);
        return wanted.Length > 0 && (about.Equals(wanted, StringComparison.OrdinalIgnoreCase) || Ends(about, " " + wanted) || Leaf(exe).Equals(wanted, StringComparison.OrdinalIgnoreCase));
    }

    private static bool Under(string exe, string end, bool anywhere)
    {
        if (anywhere ? exe.EndsWith(end, StringComparison.OrdinalIgnoreCase) : exe.Equals(end, StringComparison.OrdinalIgnoreCase)) return true;
        var place = end[..(end.LastIndexOf('\\') + 1)];
        if (place.EndsWith(@"\current\", StringComparison.OrdinalIgnoreCase)) place = place[..^8];
        return place.Trim('\\').Contains('\\') && Leaf(exe).Equals(Leaf(end), StringComparison.OrdinalIgnoreCase) && (anywhere ? exe.Contains(place, StringComparison.OrdinalIgnoreCase) : exe.StartsWith(place, StringComparison.OrdinalIgnoreCase));
    }

    public static bool Belongs(string exe, string app)
    {
        var leaf = Leaf(exe);
        if (leaf.Length == 0 || app.Contains("_crx_", StringComparison.OrdinalIgnoreCase)) return false;
        if (app.Contains('!')) return exe.Contains($"\\{app.Split('!')[0].Split('_')[0]}_", StringComparison.OrdinalIgnoreCase);
        if (app.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) && app.Contains('\\')) return app.StartsWith('{') ? Under(exe, app[(app.IndexOf('}') + 1)..], true) : Under(exe, app, false);
        return app.Split('.', ' ', '_', '-').Contains(leaf, StringComparer.OrdinalIgnoreCase) || leaf.Length > 4 && app.Contains(leaf, StringComparison.OrdinalIgnoreCase);
    }

    public static bool Blocked(string process, string name) => Whole.Contains(process) || Partly.Any(p => process.Contains(p, StringComparison.OrdinalIgnoreCase) || name.Contains(p, StringComparison.OrdinalIgnoreCase)) || Vaults().IsMatch(name);

    private static readonly Dictionary<string, (string Name, int Code)> Keys = Made();

    private static Dictionary<string, (string, int)> Made()
    {
        var all = new Dictionary<string, (string, int)>
        {
            ["return"] = ("Return", 0x0D), ["enter"] = ("Return", 0x0D), ["kp_enter"] = ("Return", 0x0D), ["tab"] = ("Tab", 0x09), ["space"] = ("Space", 0x20), ["backspace"] = ("Back", 0x08), ["delete"] = ("Delete", 0x2E), ["del"] = ("Delete", 0x2E),
            ["escape"] = ("Escape", 0x1B), ["esc"] = ("Escape", 0x1B), ["up"] = ("Up", 0x26), ["down"] = ("Down", 0x28), ["left"] = ("Left", 0x25), ["right"] = ("Right", 0x27), ["home"] = ("Home", 0x24), ["end"] = ("End", 0x23),
            ["page_up"] = ("PageUp", 0x21), ["pageup"] = ("PageUp", 0x21), ["prior"] = ("PageUp", 0x21), ["page_down"] = ("PageDown", 0x22), ["pagedown"] = ("PageDown", 0x22), ["next"] = ("PageDown", 0x22),
            ["minus"] = ("-", 0), ["-"] = ("-", 0), ["equal"] = ("=", 0), ["="] = ("=", 0), ["plus"] = ("+", 0), ["comma"] = (",", 0), [","] = (",", 0), ["period"] = (".", 0), ["."] = (".", 0), ["slash"] = ("/", 0), ["/"] = ("/", 0), ["bracketleft"] = ("[", 0), ["["] = ("[", 0), ["bracketright"] = ("]", 0), ["]"] = ("]", 0),
        };
        for (var c = 'a'; c <= 'z'; c++) all[c.ToString()] = (char.ToUpperInvariant(c).ToString(), 0);
        for (var c = '0'; c <= '9'; c++) all[c.ToString()] = (c.ToString(), 0);
        for (var n = 1; n <= 12; n++) all["f" + n] = ("F" + n, 0x6F + n);
        return all;
    }

    public static With? Flags(string text)
    {
        var all = With.None;
        foreach (var part in text.ToLowerInvariant().Split('+', StringSplitOptions.RemoveEmptyEntries))
            switch (part)
            {
                case "ctrl" or "control": all |= With.Ctrl; break;
                case "alt" or "option" or "opt": all |= With.Alt; break;
                case "shift": all |= With.Shift; break;
                case "cmd" or "command" or "super" or "meta" or "win": all |= With.Win; break;
                default: return null;
            }
        return all;
    }

    public static (string Name, int Code, With With)? Key(string text)
    {
        var parts = text == "+" ? ["plus"] : text.EndsWith("++", StringComparison.Ordinal) ? [.. text[..^2].Split('+'), "plus"] : text.Split('+', StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length == 0 || !Keys.TryGetValue(parts[^1].ToLowerInvariant(), out var key) || Flags(string.Join('+', parts[..^1])) is not { } with) return null;
        if (parts[^1].Length == 1 && char.IsAsciiLetterUpper(parts[^1][0])) with |= With.Shift;
        return (key.Name, key.Code, with);
    }

    private static string Short(string text) => text.Length <= 60 ? text : text[..(char.IsHighSurrogate(text[59]) ? 59 : 60)];

    public static Verdict Click(Control t, string process = "", string how = "left_click")
    {
        if (how == "right_click") return t.Box ? new Verdict.No("That menu could start a file. Use the window's own buttons.") : t.Secret ? new Verdict.No("That's a password field. Eevee never uses one.") : new Verdict.Go();
        if (t.Box && !t.Secret && !t.Writes && (how != "left_click" || t.Role is not ("ListItem" or "TreeItem" or "TabItem") && !Leaves().IsMatch(t.Label.Trim()))) return new Verdict.Ask(t.Label.Trim().Length == 0 ? "a button without a name" : $"“{Short(t.Label.Trim())}”");
        if (t.Secret) return new Verdict.No("That's a password field. Eevee never uses one.");
        if (t.Writes || t.Searches) return new Verdict.Go();
        var label = t.Label.Trim();
        if (Rules.Serious(t.Id) && !Rules.Serious(label)) return new Verdict.Ask($"“{Short(label.Length == 0 ? t.Id : label)}”");
        if (t.Role is "Window" or "Pane" or "Document" && !(t.Pages && Writers.Contains(process))) return new Verdict.Unsure();
        if (!label.Any(c => char.IsAsciiLetter(c) || char.IsNumber(c))) return new Verdict.Unsure();
        return Rules.Serious(label) || Starts(t) ? new Verdict.Ask($"“{Short(label)}”") : new Verdict.Go();
    }

    private const string Blind = "typing where Eevee can’t see what the box is for";

    public static Verdict Type(Control? on, bool returns = false) => on is null ? new Verdict.Ask(returns ? Blind + ", and pressing Return" : Blind) : on.Secret ? new Verdict.No("That's a password field. Eevee never types in one.") : new Verdict.Go();

    public static Verdict Press(string key, With with, Control? where, string process)
    {
        if (where is null && key.Length == 1 && (with & (With.Ctrl | With.Alt | With.Win)) == 0) return new Verdict.Ask(Blind);
        var on = where ?? new Control();
        var (ctrl, alt, shift) = (with.HasFlag(With.Ctrl), with.HasFlag(With.Alt), with.HasFlag(With.Shift));
        if (with.HasFlag(With.Win)) return new Verdict.No("That leaves the app. On Windows, shortcuts use ctrl.");
        if (ctrl && alt || alt && key is "Tab" or "Escape" or "Space" || ctrl && key == "Escape") return new Verdict.No("That leaves the app.");
        if (on.Secret && !ctrl && key is not ("Tab" or "Escape")) return new Verdict.No("That's a password field. Eevee never types in one.");
        switch (key)
        {
            case "Return": return !ctrl && !alt && !on.Box && ((on.Searches || on.Writes && (Finds().IsMatch(on.Label) || !on.Page && Browsers.Contains(process) && Addresses().IsMatch(on.Label))) || (on.Writes || on.Pages) && Writers.Contains(process)) ? new Verdict.Go() : new Verdict.Ask("Return, which may send or submit it");
            case "Back" or "Delete": return ctrl || alt || shift || !(on.Writes || on.Pages) ? new Verdict.Ask("Delete") : new Verdict.Go();
            case "Space":
                if (on.Writes || on.Pages && (Writers.Contains(process) || Browsers.Contains(process))) return new Verdict.Go();
                if (Rules.Serious(on.Label) || Rules.Serious(on.Id) || Starts(on)) return new Verdict.Ask($"“{Short(on.Label.Length == 0 ? on.Id : on.Label)}”");
                return !on.Box && on.Role is not ("" or "Window" or "Pane" or "Document") && on.Label.Any(c => char.IsAsciiLetter(c) || char.IsNumber(c)) ? new Verdict.Go() : new Verdict.Ask("Space, where Eevee can’t see what it presses");
            case "F4" when alt || ctrl: return new Verdict.Ask("Close");
            case "Q" when ctrl: return new Verdict.Ask("Quit");
            case "Tab" or "Escape" or "Up" or "Down" or "Left" or "Right" or "Home" or "End" or "PageUp" or "PageDown" when !alt: return new Verdict.Go();
            case "F5" when with == With.None && Browsers.Contains(process):
            case "F2" or "F3" or "F6" or "F11" when with == With.None: return new Verdict.Go();
        }
        if (key.Length == 1 && !ctrl && !alt) return new Verdict.Go();
        if (ctrl && !alt && (shift ? key is "Z" or "G" or "=" or "+" or "[" or "]" : key is "A" or "B" or "C" or "F" or "G" or "I" or "K" or "L" or "N" or "O" or "R" or "S" or "T" or "U" or "V" or "W" or "X" or "Y" or "Z" or "=" or "+" or "-" or "[" or "]" or "," || key.Length == 1 && char.IsAsciiDigit(key[0]))) return new Verdict.Go();
        return new Verdict.Ask($"a shortcut, {(ctrl ? "Ctrl+" : "")}{(alt ? "Alt+" : "")}{(shift ? "Shift+" : "")}{key}");
    }
}
