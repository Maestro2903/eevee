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
    private DispatcherQueue? main;

    public App(string[] args) { this.args = args; UnhandledException += (_, e) => { Note(e.Exception); e.Handled = window is not null; }; }

    public IXamlType GetXamlType(Type type) => types.GetXamlType(type);
    public IXamlType GetXamlType(string name) => types.GetXamlType(name);
    public XmlnsDefinition[] GetXmlnsDefinitions() => types.GetXmlnsDefinitions();

    public static bool Demo => ((App)Current).args.Contains("--demo");
    private string? Given(string name) => Array.IndexOf(args, name) is >= 0 and var i && i + 1 < args.Length ? args[i + 1] : null;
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
        if (Demo && !args.Contains("--new")) foreach (var s in new[] { "claude", "deepgram" }) safe.Write(s, "good");
        var ring = new KeyRing(safe, prefs, Demo ? new Nobody() : null);
        it = new Assistant(Mind(), ring, prefs, After);
        it.Copies += Copy;
        it.Opens += Show;
        window = new MainWindow(it, prefs);
        window.Closed += (_, _) => it.Stop();
        window.Activate();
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
        return new Brain(Path.Combine(at, "python", "python.exe"), at, log, Main);
    }

    private void After(TimeSpan wait, Action act)
    {
        var timer = main!.CreateTimer();
        timer.Interval = wait;
        timer.IsRepeating = false;
        timer.Tick += (_, _) => act();
        timer.Start();
    }

    public static async void Try(Func<Task> what)
    {
        try { await what(); }
        catch (Exception e) { Note(e); ((App)Current).it?.Report("That didn’t work. Try it again."); }
    }

    public void Front() => main?.TryEnqueue(() => window?.Front());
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
