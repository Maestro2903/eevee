using System.Diagnostics;
using System.Text.Json.Nodes;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.XamlTypeInfo;
using Windows.ApplicationModel.DataTransfer;

namespace Eevee;

internal sealed partial class App : Application, IXamlMetadataProvider
{
    private readonly XamlControlsXamlMetaDataProvider types = new();
    private readonly string[] args;
    private MainWindow? window;
    private Assistant? it;
    private FloatingWindow? floats;
    private Tray? tray;
    private DispatcherQueue? main;
    private Prefs? prefs;
    private bool left;

    public static void Quit()
    {
        var app = (App)Current;
        if (app.left) return;
        app.left = true;
        foreach (var end in new Action[] { () => app.it?.Stop(), () => app.tray?.Dispose(), () => { if (!Demo && app.prefs is { } p) Lid.Keep(p, false); }, () => app.dictating?.Quit(), () => app.selected?.Close(), () => app.reach?.Quit(), () => app.floats?.Quit(), () => app.window?.Close() })
            try { end(); } catch (Exception e) when (e is System.Runtime.InteropServices.COMException or InvalidOperationException or ObjectDisposedException) { Note(e); }
        app.Exit();
    }

    public static void Theme(ElementTheme now) { var app = (App)Current; app.floats?.Theme(now); app.reach?.Theme(now); }
    public static Reach? Reach => ((App)Current).reach;

    public static void Shortcut()
    {
        var app = (App)Current;
        if (app.tray is not { } tray || app.prefs is not { } prefs || app.it is not { } it) return;
        var wanted = prefs.Text("shortcut", Tray.Shortcuts[0].Name);
        if (wanted.Length == 0) { tray.NoKey(1); return; }
        if (tray.Key(1, wanted, it.Toggle) is { } got && got != wanted && prefs.Has("shortcut")) it.Report($"Another app uses {wanted}, so it’s {got} now.");
    }

    private sealed class Silence : ISound, IEar
    {
        public event Action<byte[]>? Heard { add { } remove { } }
        public event Action<string>? Lost { add { } remove { } }
        public event Action<Call>? Called { add { } remove { } }
        public event Action<bool>? Hinted { add { } remove { } }
        public event Action? Failed { add { } remove { } }
        public double SpeaksFor => 0;
        public double Level => 0.5;
        public bool Here => true;
        public Task Listen(bool talking) => Task.CompletedTask;
        public void End() { }
        public void Speak(byte[] sound) { }
        public void Say(string text, string language) { }
        public void Hush() { }
        public Task Start() => Task.CompletedTask;
        public void Hear(byte[] sound) { }
        public void Stop() { }
    }

    public App(string[] args) { this.args = args; UnhandledException += (_, e) => { Note(e.Exception); e.Handled = window is not null; }; }

    public IXamlType GetXamlType(Type type) => types.GetXamlType(type);
    public IXamlType GetXamlType(string name) => types.GetXamlType(name);
    public XmlnsDefinition[] GetXmlnsDefinitions() => types.GetXmlnsDefinitions();

    public static bool Demo => ((App)Current).args.Contains("--demo");
    public static string? Given(string name) { var args = ((App)Current).args; return Array.IndexOf(args, name) is >= 0 and var i && i + 1 < args.Length ? args[i + 1] : null; }
    public static string Folder { get; private set; } = "";
    private static string LogFile => Path.Combine(Folder, "Logs", "app.log");

    private static void Note(Exception e)
    {
        try { Directory.CreateDirectory(Path.GetDirectoryName(LogFile)!); File.AppendAllText(LogFile, $"{DateTime.Now:s} {e}\n"); } catch (IOException) { }
    }

    protected override void OnLaunched(LaunchActivatedEventArgs e)
    {
        main = DispatcherQueue.GetForCurrentThread();
        Folder = Demo && Given("--place") is { } place ? place : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Eevee");
        Look.Begin(Resources);
        var prefs = new Prefs(Path.Combine(Folder, "settings.json"));
        ISafe safe = Demo ? new Memory() : new Safe(Path.Combine(Folder, "Keys"));
        var vault = Demo ? null : new Vault(safe, prefs, () => Relay.Read(Path.Combine(Folder, "cloud.json")));
        if (vault is not null) safe = vault;
        if (Demo && !args.Contains("--new")) { foreach (var s in new[] { "claude", "deepgram", "mail" }) safe.Write(s, "good"); safe.Write("spotify", "refresh-0"); prefs.Set("mailAddress", "you@gmail.com"); }
        Body.Be((Shape)(int)Math.Clamp(prefs.Number("shape", 3), 0, 3), (int)prefs.Number("color", 1));
        Reading.Be((int)prefs.Number("textSize", 1), null);
        Lid.Keep(prefs, false);
        var ring = new KeyRing(safe, prefs, Demo ? new Nobody() : null);
        it = new Assistant(Mind(), ring, prefs, After, act => main.TryEnqueue(() => { try { act(); } catch (Exception e) { Note(e); } }));
        if (Demo) { var room = new Silence(); it.Use(room, room); } else it.Use(new Sound(), Ear);
        it.Use(safe, t => new RelaySetup(t, Path.Combine(Folder, "cloud.json"), () => File.Exists(RelayCode) ? File.ReadAllBytes(RelayCode) : null), Hello.Asks);
        it.Use(Web, Apps.Quit);
        if (vault is not null) it.Use(vault);
        it.Use(new BrowsePlace(vault is null ? safe : vault, prefs));
        it.Rings += Ring;
        it.Tells += (title, text) => tray?.Tell(title, text);
        it.Plays += Play;
        it.Changed += p => { if (p.HasFlag(Part.Ringers)) Wait(); };
        it.Copies += Copy;
        it.Opens += Show;
        window = new MainWindow(it, prefs);
        it.InWindow = () => window.Seen;
        window.Activated += (_, a) => { if (a.WindowActivationState == WindowActivationState.Deactivated) it.WentOut(); else it.CameIn(); };
        window.AppWindow.Closing += (_, c) =>
        {
            if (left) return;
            c.Cancel = true;
            if (!Demo && it.Setup != Setup.NeedsKeys && prefs.Yes("stays", true)) { window.AppWindow.Hide(); it.WentOut(); return; }
            main.TryEnqueue(Quit);
        };
        Rules.Spelled = Spelling.Knows;
        it.Locked = Locked;
        it.Quiet = Calm.Now;
        it.OthersListen = Calm.OthersListen;
        reach = new Reach(it, prefs, Folder);
        floats = new FloatingWindow(it, prefs, Front);
        Eyes.Mine.Add(WinRT.Interop.WindowNative.GetWindowHandle(floats));
        Eyes.Mine.Add(Handle);
        floats.Theme(window.Root.RequestedTheme);
        ring.HearsHere = !Demo && Ear.Here;
        near = new Near(it, Ear);
        tray = new Tray(Front, () => [("Open Eevee", false, Front), (it.Talking ? "End the conversation" : "Talk", false, it.Toggle), null, ("Answer to “Eevee”", it.Wakes, () => it.Wakes = !it.Wakes), ("Circle something on the screen", false, () => reach?.Board?.Begin()), ("Stop what Eevee’s doing", false, it.Interrupt), ("Copy what I said", false, () => dictating?.CopyLast()), null, ("Quit", false, Quit)]);
        tray.Slept += sleeps => { it.Signal(sleeps ? "mac_sleeps" : "mac_wakes"); if (!sleeps) _ = it.Listen(); };
        it.Changed += p => { if ((p & (Part.Phones | Part.Setup)) != 0) KeepAwake(); };
        minds = main.CreateTimer();
        minds.Interval = TimeSpan.FromSeconds(8);
        minds.Tick += (_, _) => { it.LookAtMic(); if (prefs.Yes("lidAwake")) KeepAwake(); };
        minds.Start();
        updates = new Updates(typeof(App).Assembly.GetName().Version!.ToString(3), System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture == System.Runtime.InteropServices.Architecture.Arm64 ? "ARM64" : "x64", Path.Combine(Folder, "Update"), prefs, Newer);
        if (!Demo)
        {
            if (prefs.Text("lastVersion") is { Length: > 0 } was && Release.Newer(updates.Version, was)) it.Mention($"Eevee was updated to {updates.Version}.");
            prefs.Set("lastVersion", updates.Version);
            looks = window.DispatcherQueue.CreateTimer();
            looks.Interval = TimeSpan.FromSeconds(40);
            looks.Tick += (t, _) => { t.Interval = TimeSpan.FromMinutes(5); _ = updates.Tick(() => CanUpdate && it.Idle); };
            looks.Start();
        }
        var board = reach.Board = new Board(it, tray);
        board.Changed += () => it.Teach(board.Lesson is { } l ? l.Looking ? "Looking" : l.Text : "");
        dictating = new Dictating(it, prefs, Ear, tray);
        selected = new Selected(it, prefs, dictating, tray);
        it.Busy = () => dictating.On || selected.On;
        it.Changed += p => { if ((p & (Part.Voice | Part.Setup)) != 0) tray.Tip(it.Setup == Setup.Failed ? "Eevee needs a look" : it.Talking ? "Eevee, listening" : it.Ready ? "Eevee, say its name" : it.Deaf is { } why ? "Eevee. " + why[..Math.Min(100, why.Length)] : "Eevee"); };
        this.prefs = prefs;
        Shortcut();
        dictating.Shortcut();
        selected.Shortcut();
        board.Shortcut(prefs);
        Wait();
        if (!args.Contains("--quiet") || !ring.CanWrite && vault?.On != true) window.Activate();
        _ = it.Launch();
        if (Demo && Given("--look") is { } look) _ = new Tour(it, window, look).Run();
    }

    private IBrain Mind()
    {
        void Main(Action act) => main!.TryEnqueue(() => { try { act(); } catch (Exception e) { Note(e); } });
        var log = Path.Combine(Folder, "Logs", "brain.log");
        if (Demo && Given("--brain") is { } repo)
            return new Pretending(new Brain(Path.Combine(repo, ".venv", "Scripts", "python.exe"), repo, log, Main, "tests/demo_brain.py", new Dictionary<string, string> { ["EEVEE_DEMO"] = "1" }), Folder);
        var at = Path.Combine(AppContext.BaseDirectory, "brain");
        return new Brain(Path.Combine(at, "python", "python.exe"), at, log, Main, more: new Dictionary<string, string> { ["EEVEE_FILMS"] = Environment.ProcessPath ?? "" });
    }

    private void After(TimeSpan wait, Action act)
    {
        var timer = main!.CreateTimer();
        timer.Interval = wait;
        timer.IsRepeating = false;
        timer.Tick += (_, _) => act();
        timer.Start();
    }

    private DispatcherQueueTimer? minds;
    public static void KeepAwake()
    {
        if (Current is not App { it: { } it, prefs: { } prefs }) return;
        var lid = prefs.Yes("lidAwake") && !Lid.Tired;
        Awake.Keep(lid || prefs.Yes("awake") && it.Setup == Setup.Ready && it.Phones.Items.Count > 0);
        if (!Demo) Lid.Keep(prefs, lid);
    }

    private Updates? updates;
    private DispatcherQueueTimer? looks;
    public static Updates? Updates => ((App)Current).updates;
    public static bool CanUpdate => File.Exists(Path.Combine(AppContext.BaseDirectory, "unins000.exe"));
    private static void Newer(string installer)
    {
        using var _ = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(installer, "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /reopen=yes") { UseShellExecute = false });
        Quit();
    }
    private Reach? reach;
    private Near? near;
    private Dictating? dictating;
    private Selected? selected;
    private static readonly Ear Ear = new(Path.Combine(AppContext.BaseDirectory, "Ear"));
    public static FloatingWindow? Floats => ((App)Current).floats;
    public static Dictating? Dictating => ((App)Current).dictating;
    public static Selected? Selected => ((App)Current).selected;
    public static bool InFront => ((App)Current).window?.Seen == true;
    private DispatcherQueueTimer? alarm;

    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern nint OpenInputDesktop(uint how, [System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.Bool)] bool inherit, uint rights);
    [System.Runtime.InteropServices.DllImport("user32.dll")][return: System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.Bool)] private static extern bool CloseDesktop(nint desk);
    public static Microsoft.UI.Xaml.Controls.ToggleSwitch Stay()
    {
        var prefs = ((App)Current).prefs!;
        var s = new Microsoft.UI.Xaml.Controls.ToggleSwitch { IsOn = prefs.Yes("awake"), OnContent = "", OffContent = "", MinWidth = 0, Margin = new Thickness(0, 0, -12, 0) };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(s, "Keep this PC awake");
        s.Toggled += (_, _) => { prefs.Set("awake", s.IsOn); Awake.Keep(s.IsOn); };
        return s;
    }

    public static void Settings(string part) => ((App)Current).window?.Parts(part);
    public static void Say(string why) => ((App)Current).it?.Report(why);
    public static bool Locked() { var desk = OpenInputDesktop(0, false, 0x100); if (desk == 0) return true; CloseDesktop(desk); return false; }

    private void Wait()
    {
        alarm ??= Alarm();
        alarm.Stop();
        if (it?.NextRing is not { } next) return;
        alarm.Interval = TimeSpan.FromSeconds(Math.Clamp((next - DateTimeOffset.UtcNow).TotalSeconds + 0.05, 0.05, 60));
        alarm.Start();
    }

    private DispatcherQueueTimer Alarm() { var t = main!.CreateTimer(); t.IsRepeating = false; t.Tick += (_, _) => { it?.Tick(); Wait(); }; return t; }

    [System.Runtime.InteropServices.DllImport("winmm.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)][return: System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.Bool)] private static extern bool PlaySoundW(string file, nint module, uint how);

    [System.Runtime.InteropServices.DllImport("winmm.dll", EntryPoint = "PlaySoundW")][return: System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.Bool)] private static extern bool PlayHeld(byte[]? wave, nint module, uint how);

    private static void Play(byte[] wave)
    {
        if (Demo || wave.Length < 44 || wave[0] != 'R') return;
        PlayHeld(null, 0, 0);
        _ = Task.Run(() => PlayHeld(wave, 0, 4 | 2));
    }

    private void Ring(Ringer r, bool late)
    {
        if (!Demo) PlaySoundW(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "Media", r.Reminder ? "Windows Notify Calendar.wav" : "Alarm01.wav"), 0, 0x20000 | 1 | 2);
        tray?.Tell(r.Title, r.Reminder ? late ? $"You asked to be reminded {r.At.ToLocalTime():g}." : "You asked to be reminded now." : "Time’s up.");
    }

    public static async void Try(Func<Task> what)
    {
        try { await what(); }
        catch (Exception e) { Note(e); ((App)Current).it?.Report("That didn’t work. Try it again."); }
    }

    public void Front() => main?.TryEnqueue(() => window?.Front());
    private static string RelayCode => Path.Combine(AppContext.BaseDirectory, "relay.js");
    public static Task<bool> Sure(string title, string text, string yes) => ((App)Current).window is { } w ? w.Sure(title, text, yes) : Task.FromResult(false);
    public static nint Handle => WinRT.Interop.WindowNative.GetWindowHandle(((App)Current).window);

    public static void Copy(string text)
    {
        var all = new DataPackage();
        all.SetText(text);
        try { Clipboard.SetContent(all); } catch (System.Runtime.InteropServices.COMException) { }
    }

    public static void Web(string address)
    {
        if (!Uri.TryCreate(address, UriKind.Absolute, out var url) || url.Scheme is not ("https" or "http") || url.UserInfo.Length > 0) return;
        try { Process.Start(new ProcessStartInfo(url.AbsoluteUri) { UseShellExecute = true })?.Dispose(); } catch (System.ComponentModel.Win32Exception) { }
    }

    private static readonly string Explorer = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe");
    private static readonly HashSet<string> Opened = [".pdf", ".txt", ".md", ".rtf", ".csv", ".docx", ".xlsx", ".pptx", ".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".heic", ".tif", ".tiff", ".mp3", ".m4a", ".wav", ".flac", ".mp4", ".mov", ".m4v", ".mkv"];

    public static void Reveal(string path)
    {
        if (!Path.IsPathFullyQualified(path) || path.StartsWith(@"\\", StringComparison.Ordinal) || path.Contains('"') || !Path.Exists(path)) return;
        try { Process.Start(new ProcessStartInfo(Explorer, $"/select,\"{path}\"") { UseShellExecute = false })?.Dispose(); } catch (System.ComponentModel.Win32Exception) { }
    }

    public static void Show(string path)
    {
        if (Words.IsWeb(path)) { Web(path); return; }
        if (!Path.IsPathFullyQualified(path) || path.StartsWith(@"\\", StringComparison.Ordinal)) return;
        try
        {
            if (Directory.Exists(path)) Process.Start(new ProcessStartInfo(Explorer) { ArgumentList = { path }, UseShellExecute = false })?.Dispose();
            else if (!File.Exists(path)) ((App)Current).it?.Report("That file isn’t there any more.");
            else if (Opened.Contains(Path.GetExtension(path).ToLowerInvariant())) Process.Start(new ProcessStartInfo(path) { UseShellExecute = true })?.Dispose();
            else Process.Start(new ProcessStartInfo(Explorer, $"/select,\"{path}\"") { UseShellExecute = false })?.Dispose();
        }
        catch (System.ComponentModel.Win32Exception) { ((App)Current).it?.Report("No app on this PC opens that file."); }
    }

    private sealed class Nobody : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage ask, CancellationToken until) => Task.FromResult(new HttpResponseMessage(System.Net.HttpStatusCode.OK)
        {
            Content = new StringContent("""{"data":[{"id":"claude-haiku-5-5","display_name":"Claude Haiku 5.5","max_input_tokens":1000000},{"id":"claude-sonnet-5-6","display_name":"Claude Sonnet 5.6","max_input_tokens":1000000},{"id":"claude-opus-5-6","display_name":"Claude Opus 5.6","max_input_tokens":1000000}]}"""),
        });
    }

    private sealed class Pretending(Brain brain, string place) : IBrain
    {
        public event Action<JsonObject>? Came { add => brain.Came += value; remove => brain.Came -= value; }
        public event Action? Ended { add => brain.Ended += value; remove => brain.Ended -= value; }
        public Task Start(JsonObject config)
        {
            foreach (var n in new[] { "deepgram_http", "anthropic_url", "spotify_api", "spotify_accounts" }) config[n] = "http://127.0.0.1:8791";
            config["deepgram_ws"] = "ws://127.0.0.1:8791";
            config["data_dir"] = Path.Combine(place, "data");
            config["folder"] = Path.Combine(place, "Eevee");
            return brain.Start(config);
        }
        public void Stop() => brain.Stop();
        public void Send(string type, JsonObject? data = null) => brain.Send(type, data);
        public void Write(string talk, Action ended) => brain.Write(talk, ended);
        public ILine Talk(string talk, Call call, Action<byte[]> sound, Action hush, Action ended) => brain.Talk(talk, call, sound, hush, ended);
    }
}
