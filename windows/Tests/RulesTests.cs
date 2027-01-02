using System.Runtime.CompilerServices;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Xunit;

namespace Eevee.Tests;

public class RulesTests
{
    private static string Repo([CallerFilePath] string here = "") => Path.GetFullPath(Path.Combine(Path.GetDirectoryName(here)!, "..", ".."));
    private static readonly Verdict Go = new Verdict.Go();

    [Fact]
    public void TheRulesAndThePageScriptAreTheMacs()
    {
        var mac = File.ReadAllText(Path.Combine(Repo(), "app", "Sources", "Eevee", "BrowserRules.swift")).ReplaceLineEndings("\n");
        foreach (var (name, ours) in new[] { ("watch", Script.Watch), ("tools", Script.Tools), ("read", Script.Read), ("about", Script.About), ("click", Script.Click), ("fill", Script.Fill), ("choose", Script.Choose) })
        {
            var theirs = Regex.Match(mac, $"static let {name} = #\"\"\"\n(.*?)\n    \"\"\"#", RegexOptions.Singleline).Groups[1].Value;
            Assert.Equal(string.Join('\n', theirs.Split('\n').Select(l => l.StartsWith("    ") ? l[4..] : l)), ours.ReplaceLineEndings("\n"));
        }
        var ending = Regex.Match(mac, "let ending = \"(.*?)\"").Groups[1].Value;
        var mine = File.ReadAllText(Path.Combine(Repo(), "windows", "Core", "Rules.cs")).Replace("\"\"", "\"");
        foreach (Match m in Regex.Matches(mac, "NSRegularExpression\\(\\s*pattern: #\"(.*?)\"#,", RegexOptions.Singleline)) Assert.Contains(m.Groups[1].Value.Replace(@"\#(ending)", ending), mine);
        var homes = Regex.Match(mac, @"static let homes = \[(.*?)\]").Groups[1].Value;
        Assert.Contains(homes, mine);
    }

    [Theory]
    [InlineData("https://example.com/a?b=1", true), InlineData("http://news.example.co.in", true), InlineData("https://8.8.8.8/", true), InlineData("https://10.example.com", true), InlineData("https://notlocal.com", true)]
    [InlineData("http://2130706433/", false), InlineData("http://0x7f.0.0.1/", false), InlineData("http://127.1/", false), InlineData("data:text/html,x", false), InlineData("http://localhost.:3000", false), InlineData("http://printer.local./", false), InlineData("https://fritz.box", false)]
    [InlineData("https://a.routerlogin.net", false), InlineData("https://127.0.0.1.nip.io", false), InlineData("http://192.168.1.1", false), InlineData("http://[::1]/", false), InlineData("https://me:pw@example.com", false), InlineData("https://me@example.com", false), InlineData("file:///C:/x", false), InlineData("http://router/", false), InlineData("http://100.100.100.1/", false)]
    public void OnlyAddressesOutside(string address, bool opens) => Assert.Equal(opens, Rules.Openable(address));

    [Fact]
    public async Task InsideIsKnownByItsBytes()
    {
        var six = new byte[16];
        six[15] = 1;
        Assert.True(Rules.Inside(six));
        Assert.True(Rules.Inside([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 10, 0, 0, 1]));
        Assert.False(Rules.Inside([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 8, 8, 8, 8]));
        Assert.True(Rules.Inside([0xfd, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1]));
        Assert.False(Rules.Inside([0x26, 0x06, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1]));
        Assert.True(await Rules.LeadsInside("localhost"));
    }

    [Fact]
    public void SeriousClicksAsk()
    {
        static Verdict Click(string label, string role = "Button", string id = "", bool secret = false) => HandRules.Click(new(role, label, id, secret));
        foreach (var label in new[] { "Send", "Send Message", "Place Order", "Buy Now", "Pay ₹499", "Delete", "Move to Trash", "Submit", "Confirm", "Log out", "Don’t Save", "Post", "Accept all", "sendButton", "Empty Recycle Bin" }) Assert.IsType<Verdict.Ask>(Click(label));
        foreach (var label in new[] { "Bold", "Next", "Cancel", "Search", "Sender", "Sendai weather", "Postcode", "File", "42" }) Assert.Equal(Go, Click(label));
        foreach (var label in new[] { "", "发送", "▶︎" }) Assert.IsType<Verdict.Unsure>(Click(label));
        Assert.Equal(new Verdict.Ask("“sendButton”"), Click("", id: "sendButton"));
        Assert.IsType<Verdict.No>(Click("Password", "Edit", secret: true));
        Assert.Equal(Go, Click("Send a message", "Edit"));
    }

    [Fact]
    public void KeysThatSendLeaveOrDeleteAsk()
    {
        static Verdict Key(string text, Control? on = null, string app = "WhatsApp") => HandRules.Key(text) is not { } k ? new Verdict.No("no such key") : HandRules.Press(k.Name, k.With, on ?? new("Edit"), app);
        var ask = new Verdict.Ask("Return, which may send or submit it");
        Assert.Equal((ask, ask, Go), (Key("Return"), Key("ctrl+Return", app: "notepad"), Key("Return", app: "notepad")));
        Assert.Equal((Go, ask, ask), (Key("Return", new("Edit", "Search or enter address")), Key("Return", new("Edit", "Card holder")), Key("Return", new())));
        Assert.Equal(new Verdict.Ask("“Pay”"), Key("space", new("Button", "Pay")));
        Assert.Equal((new Verdict.Ask("Delete"), Go, new Verdict.Ask("Quit"), new Verdict.Ask("Close")), (Key("ctrl+BackSpace"), Key("BackSpace"), Key("ctrl+q"), Key("alt+F4")));
        foreach (var away in new[] { "alt+Tab", "win+r", "cmd+c", "ctrl+Escape", "ctrl+shift+Escape", "ctrl+alt+Delete", "ctrl+alt+t", "alt+space", "super+l" }) Assert.IsType<Verdict.No>(Key(away));
        foreach (var sends in new[] { "ctrl+shift+d", "ctrl+d", "ctrl+p", "ctrl+Return", "alt+s", "ctrl+h", "shift+Delete", "F8", "ctrl+shift+Delete" }) Assert.IsType<Verdict.Ask>(Key(sends, app: "OUTLOOK"));
        foreach (var fine in new[] { "ctrl+c", "ctrl+v", "ctrl+z", "ctrl+shift+z", "ctrl+a", "ctrl+f", "ctrl+s", "Up", "shift+Right", "ctrl+Left", "a", "ctrl++", "+" }) Assert.Equal(Go, Key(fine));
        Assert.IsType<Verdict.No>(Key("a", new("Edit", Secret: true)));
        Assert.Equal(Go, Key("Tab", new("Edit", Secret: true)));
        Assert.True(HandRules.Key("ctrl+S") is { Name: "S", With: With.Ctrl | With.Shift } && HandRules.Key("nonsense") is null && HandRules.Key("hyper+a") is null && HandRules.Key("") is null);
    }

    [Fact]
    public void ReturnNeverRunsACommand()
    {
        var ask = new Verdict.Ask("Return, which may send or submit it");
        static Verdict Return(Control on, string app) => HandRules.Press("Return", With.None, on, app);
        Assert.Equal((ask, ask, ask), (Return(new("Edit", "Address Bar"), "explorer"), Return(new("Edit", "Terminal 1, powershell"), "Code"), Return(new("Edit", "Address"), "OUTLOOK")));
        Assert.Equal((Go, Go), (Return(new("Edit", "Address and search bar"), "msedge"), Return(new("Edit", "Address bar"), "chrome")));
    }

    [Fact]
    public void WhatCantBeSeenIsAskedAbout()
    {
        foreach (var role in new[] { "Window", "Pane", "Document" }) Assert.IsType<Verdict.Unsure>(HandRules.Click(new(role, "Telegram"), "Telegram"));
        Assert.Equal(Go, HandRules.Click(new("Document", "Text editor"), "notepad"));
        Assert.IsType<Verdict.Ask>(HandRules.Type(null));
        Assert.IsType<Verdict.Ask>(HandRules.Press("A", With.None, null, "notepad"));
        Assert.IsType<Verdict.No>(HandRules.Type(new("Edit", "Password", Secret: true)));
        Assert.Equal(Go, HandRules.Type(new("Edit", "Message")));
    }

    [Fact]
    public void OnlyTheAppThatWasNamedIsUsed()
    {
        const string word = @"C:\Program Files\Microsoft Office\root\Office16\WINWORD.EXE", edge = @"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe", whats = @"C:\Program Files\WindowsApps\5319275A.WhatsAppDesktop_2.1_x64__cv1g1gvanyjgm\WhatsApp.Root.exe";
        Assert.True(HandRules.Named(word, "Microsoft Word", "Word") && HandRules.Named(edge, "Microsoft Edge", "edge") && HandRules.Named(whats, "WhatsApp", "WhatsApp"));
        Assert.False(HandRules.Named(@"C:\Windows\explorer.exe", "Windows Explorer", "WhatsApp") || HandRules.Named(edge, "Microsoft Edge", "Gmail") || HandRules.Named(edge, "Microsoft Edge", "Outlook"));
        Assert.True(HandRules.Belongs(word, "Microsoft.Office.WINWORD.EXE.15") && HandRules.Belongs(edge, "MSEdge") && HandRules.Belongs(whats, "5319275A.WhatsAppDesktop_cv1g1gvanyjgm!App") && HandRules.Belongs(@"C:\Windows\System32\notepad.exe", @"{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\notepad.exe"));
        Assert.False(HandRules.Belongs(@"C:\Program Files\Outlook\OUTLOOK.EXE", "5319275A.WhatsAppDesktop_cv1g1gvanyjgm!App") || HandRules.Belongs("", "MSEdge") || HandRules.Belongs(edge, "Microsoft.Office.WINWORD.EXE.15"));
    }

    [Fact]
    public void AnotherAppWithTheSameFileNameOrTitleIsNotIt()
    {
        const string chrome = @"C:\Program Files\Google\Chrome\Application\chrome.exe";
        Assert.False(HandRules.Belongs(chrome, "Chrome._crx_fmgjjmmmlfnkbppncabfkddbjimcfncm"));
        Assert.True(HandRules.Belongs(chrome, "Chrome") && HandRules.Belongs(@"C:\Games\One\launcher.exe", @"C:\Games\One\launcher.exe") && HandRules.Belongs(@"C:\Program Files\One\launcher.exe", @"{6D809377-6AF0-444B-8957-A3773F02200E}\One\launcher.exe"));
        Assert.True(HandRules.Belongs(@"C:\Users\x\AppData\Local\Foo\app-1.2.3\Foo.exe", @"C:\Users\x\AppData\Local\Foo\Foo.exe") && HandRules.Belongs(@"C:\Users\x\scoop\apps\foo\1.2\foo.exe", @"C:\Users\x\scoop\apps\foo\current\foo.exe"));
        Assert.False(HandRules.Belongs(@"C:\Other\launcher.exe", @"C:\launcher.exe") || HandRules.Belongs(@"C:\Windows\Temp\notepad.exe", @"{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\sub\notepad.exe"));
        Assert.False(HandRules.Belongs(@"C:\Games\Two\launcher.exe", @"C:\Games\One\launcher.exe") || HandRules.Belongs(@"C:\Program Files\Two\launcher.exe", @"{6D809377-6AF0-444B-8957-A3773F02200E}\One\launcher.exe"));
        Assert.False(HandRules.Named(@"C:\Program Files\WindowsApps\Telegram_1_x64__a\Telegram.exe", "Telegram Desktop", "Slack"));
        Assert.True(HandRules.Console("ConsoleWindowClass") && !HandRules.Console("Notepad"));
    }

    [Fact]
    public void AFileDialogCantStartAProgram()
    {
        static Verdict In(string label, string role, string how = "left_click") => HandRules.Click(new(role, label, Box: true), "notepad++", how);
        foreach (var label in new[] { "Save", "Open", "OK", "Yes" }) Assert.IsType<Verdict.Ask>(In(label, "Button"));
        Assert.Equal((Go, Go, Go), (In("Cancel", "Button"), In("x.bat", "ListItem"), In("File name:", "Edit")));
        foreach (var (label, role) in new[] { ("Open", ""), ("Open anyway", "Hyperlink"), ("Open", "MenuItem"), ("", "Pane") }) Assert.IsType<Verdict.Ask>(In(label, role));
        Assert.IsType<Verdict.No>(In("x.bat", "ListItem", "right_click"));
        Assert.IsType<Verdict.Ask>(In("x.bat", "ListItem", "double_click"));
        Assert.IsType<Verdict.Ask>(In("x.bat", "ListItem", "left_click_drag"));
        Assert.IsType<Verdict.Ask>(HandRules.Press("Return", With.None, new("Edit", "File name:", Box: true), "notepad++"));
        Assert.Equal(Go, HandRules.Press("Return", With.None, new("Edit", "Text"), "notepad++"));
        Assert.Equal(Go, HandRules.Click(new("Button", "Bold"), "WINWORD", "right_click"));
    }

    [Fact]
    public void RunningCodeAsks()
    {
        foreach (var label in new[] { "Run", "Run Module", "Debug", "Execute query", "Install" }) Assert.IsType<Verdict.Ask>(HandRules.Click(new("MenuItem", label), "idle"));
        Assert.IsType<Verdict.Ask>(HandRules.Click(new("Hyperlink", "Run"), "Code"));
        Assert.Equal(Go, HandRules.Click(new("ListItem", "Nachos: going for a run"), "WhatsApp"));
        Assert.Equal(Go, HandRules.Press("F5", With.None, new("Document"), "chrome"));
        Assert.IsType<Verdict.Ask>(HandRules.Press("F5", With.None, new("Edit"), "Code"));
    }

    [Fact]
    public void ReturnInAPagesAddressFieldAsks()
    {
        foreach (var label in new[] { "Email address", "Delivery address line 1" }) Assert.IsType<Verdict.Ask>(HandRules.Press("Return", With.None, new("Edit", label, Page: true), "chrome"));
        Assert.Equal(Go, HandRules.Press("Return", With.None, new("Edit", "Address and search bar"), "chrome"));
    }

    [Fact]
    public void SpaceNeverPressesWhatCantBeRead()
    {
        foreach (var on in new Control?[] { null, new("Button"), new("Button", "发送"), new("Pane", "Telegram"), new("Button", "Save", Box: true), new("MenuItem", "Run") }) Assert.IsType<Verdict.Ask>(HandRules.Press("Space", With.None, on, "Telegram"));
        foreach (var on in new Control[] { new("Edit", "Message"), new("CheckBox", "Dark mode"), new("Button", "Bold") }) Assert.Equal(Go, HandRules.Press("Space", With.None, on, "Telegram"));
        Assert.Equal(Go, HandRules.Press("Space", With.None, new("Document", "News"), "chrome"));
    }

    [Fact]
    public void AYesForTypingSaysWhenItPressesReturn()
    {
        Assert.NotEqual(HandRules.Type(null), HandRules.Type(null, true));
        Assert.Contains("Return", ((Verdict.Ask)HandRules.Type(null, true)).Label);
    }

    [Fact]
    public void SomeAppsAreNeverUsed()
    {
        foreach (var (process, name) in new[] { ("WindowsTerminal", "Terminal"), ("powershell", "Windows PowerShell"), ("cmd", "Command Prompt"), ("SystemSettings", "Settings"), ("regedit", "Registry Editor"), ("1Password", "1Password"), ("Bitwarden", "Bitwarden"), ("KeePassXC", "KeePassXC"), ("Eevee", "Eevee"), ("x", "Proton Pass"), ("taskmgr", "Task Manager") }) Assert.True(HandRules.Blocked(process, name), name);
        foreach (var (process, name) in new[] { ("explorer", "Windows Explorer"), ("File Explorer", "File Explorer"), ("Settings", "Settings"), ("windows.immersivecontrolpanel_cw5n1h2txyewy!App", "Settings"), ("Tabby", "Tabby"), ("MobaXterm", "MobaXterm"), ("AnyDesk", "AnyDesk"), ("TeamViewer", "TeamViewer") }) Assert.True(HandRules.Blocked(process, name), name);
        foreach (var (process, name) in new[] { ("notepad", "Notepad"), ("chrome", "Google Chrome"), ("WhatsApp", "WhatsApp"), ("Photos", "Passport photos"), ("mspaint", "Paint") }) Assert.False(HandRules.Blocked(process, name), name);
    }
}
