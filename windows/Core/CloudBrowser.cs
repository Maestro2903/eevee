using System.Collections.Concurrent;
using System.Net;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json.Nodes;

namespace Eevee;

public abstract record Way { public sealed record Go : Way; public sealed record Secure(string To) : Way; public sealed record No(string Why) : Way; }

public sealed class CloudBrowser(string key, Uri? at = null) : IPage, IDisposable
{
    public static readonly Uri Home = new("https://api.browserbase.com");
    private readonly Uri home = at ?? Home;
    private readonly HttpClient web = new(new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false }) { Timeout = TimeSpan.FromSeconds(25) };
    private readonly ConcurrentDictionary<int, TaskCompletionSource<JsonObject>> waiting = [];
    private readonly SemaphoreSlim sends = new(1, 1);
    private readonly HashSet<string> frames = [], closing = [];
    private ClientWebSocket? socket;
    private TaskCompletionSource<bool>? turn;
    private string id = "", target = "", page = "", frame = "", latest = "";
    private int next, begun;
    private int? world;

    public string Failed { get; set; } = "";
    public string Said { get; set; } = "";
    public bool Opened => socket is not null;
    public bool Loading { get; private set; }
    public string Live { get; private set; } = "";
    public string Address { get; private set; } = "";
    public string Goal { get; private set; } = "";
    public string Turn { get; private set; } = "";
    public int Turns { get; private set; }
    public string? Context { get; set; }
    public event Action? Changed;
    public event Action? Ended;

    public string? Trusts(string text, params string[] schemes) => Uri.TryCreate(text, UriKind.Absolute, out var u) && schemes.Contains(u.Scheme) && u.UserInfo.Length == 0
        && (u.Host == "browserbase.com" || u.Host.EndsWith(".browserbase.com", StringComparison.Ordinal) || home != Home && u.Host == home.Host) ? u.AbsoluteUri : null;

    public static string Region(double east) => east switch { < -6.5 => "us-west-2", < -1.5 => "us-east-1", < 4.6 => "eu-central-1", _ => "ap-southeast-1" };

    private async Task<JsonNode?> Rest(HttpMethod how, string path, JsonObject? body = null)
    {
        using var ask = new HttpRequestMessage(how, new Uri(home, path));
        ask.Headers.Add("X-BB-API-Key", key);
        if (body is not null) ask.Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json");
        string said;
        HttpStatusCode code;
        try { using var reply = await web.SendAsync(ask); (said, code) = (await reply.Content.ReadAsStringAsync(), reply.StatusCode); }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or InvalidOperationException) { throw new SignInProblem("Browserbase couldn’t be reached. Check your connection."); }
        switch ((int)code)
        {
            case >= 200 and < 300: try { return said.Length == 0 ? null : JsonNode.Parse(said); } catch (System.Text.Json.JsonException) { return null; }
            case 401 or 403: throw new SignInProblem("Browserbase didn’t accept its key. Check it in Settings, under Tools.");
            case 402: throw new SignInProblem("There’s no browser time left on your Browserbase plan.");
            case 404: throw new SignInProblem("Browserbase couldn’t find that.");
            case 429: throw new SignInProblem("Too many browsers are open at Browserbase. Try again in a minute.");
            default: throw new SignInProblem("Browserbase isn’t working right now. Try again in a moment.");
        }
    }

    public async Task<int> Minutes()
    {
        var project = (await Rest(HttpMethod.Get, "v1/projects") as JsonArray)?.OfType<JsonObject>().FirstOrDefault()?.Text("id") ?? "";
        if (project.Length == 0) throw new SignInProblem("That key has no project at Browserbase.");
        try { return (await Rest(HttpMethod.Get, $"v1/projects/{Uri.EscapeDataString(project)}/usage") as JsonObject)?.Whole("browserMinutes") ?? 0; } catch (SignInProblem) { return 0; }
    }

    public async Task<string> NewContext() => await Rest(HttpMethod.Post, "v1/contexts", []) is JsonObject made && Guid.TryParse(made.Text("id"), out _) ? made.Text("id") : throw new SignInProblem("Browserbase couldn’t keep your sign-ins. Try again.");
    public async Task Forget(string context) { if (!Guid.TryParse(context, out _)) return; try { await Rest(HttpMethod.Delete, $"v1/contexts/{context}"); } catch (SignInProblem e) when (e.Message.EndsWith("find that.", StringComparison.Ordinal)) { } }

    public async Task Begin(string goal)
    {
        if (socket is not null) { Goal = goal; Changed?.Invoke(); return; }
        var mine = ++begun;
        var settings = new JsonObject { ["viewport"] = new JsonObject { ["width"] = 1280, ["height"] = 800 }, ["blockAds"] = true, ["solveCaptchas"] = false, ["recordSession"] = false, ["logSession"] = false };
        if (Context is not null) settings["context"] = new JsonObject { ["id"] = Context, ["persist"] = true };
        var made = await Rest(HttpMethod.Post, "v1/sessions", new JsonObject { ["browserSettings"] = settings, ["timeout"] = 1800, ["keepAlive"] = false, ["region"] = Region(TimeZoneInfo.Local.GetUtcOffset(DateTime.Now).TotalHours) }) as JsonObject;
        var its = made?.Text("id") ?? "";
        if (its.Length == 0 || its.Any(c => !char.IsAsciiLetterOrDigit(c) && c != '-')) throw new SignInProblem("Browserbase couldn’t open a browser.");
        ClientWebSocket? way = null;
        void Mine() { if (begun != mine) throw new SignInProblem("The browser was closed."); }
        try
        {
            var to = Trusts(made!.Text("connectUrl"), home == Home ? ["wss"] : ["ws", "wss"]) ?? throw new SignInProblem("Browserbase couldn’t open a browser.");
            Mine();
            id = its;
            way = new ClientWebSocket();
            using (var patience = new CancellationTokenSource(TimeSpan.FromSeconds(25))) await way.ConnectAsync(new Uri(to), patience.Token);
            Mine();
            socket = way;
            _ = Receive(way);
            await Attach();
            Mine();
            var live = "";
            try { live = Trusts((await Rest(HttpMethod.Get, $"v1/sessions/{its}/debug") as JsonObject)?.Text("debuggerFullscreenUrl") ?? "", home == Home ? ["https"] : ["http", "https"]) ?? ""; } catch (SignInProblem) { }
            Mine();
            (Live, Goal) = (live, goal);
            Changed?.Invoke();
        }
        catch (Exception e) when (e is not OutOfMemoryException)
        {
            var held = begun == mine && id == its;
            if (begun == mine) await End();
            if (!held) { way?.Dispose(); await Release(its); }
            throw e as SignInProblem ?? new SignInProblem("Browserbase’s browser didn’t answer.");
        }
    }

    private async Task Release(string which) { try { await Rest(HttpMethod.Post, $"v1/sessions/{which}", new() { ["status"] = "REQUEST_RELEASE" }); } catch (SignInProblem) { } }

    private async Task Attach()
    {
        var there = (await Call("Target.getTargets", whole: true)).Objects("targetInfos").FirstOrDefault(t => t.Text("type") == "page");
        target = there?.Text("targetId") is { Length: > 0 } one ? one : (await Call("Target.createTarget", new() { ["url"] = "about:blank" }, true)).Text("targetId");
        page = (await Call("Target.attachToTarget", new() { ["targetId"] = target, ["flatten"] = true }, true)).Text("sessionId");
        if (page.Length == 0) throw new SignInProblem("Browserbase’s browser didn’t answer.");
        await Call("Page.enable");
        frame = (await Call("Page.getFrameTree")).Inside("frameTree")?.Inside("frame")?.Text("id") is { Length: > 0 } f ? f : target;
        await Call("Fetch.enable", Documents);
        await Call("Page.addScriptToEvaluateOnNewDocument", new() { ["source"] = Script.Watch, ["worldName"] = "eevee" });
        Tell("Browser.setDownloadBehavior", new() { ["behavior"] = "deny" }, true);
        await Call("Target.setAutoAttach", Attaching);
        await Call("Target.setDiscoverTargets", new() { ["discover"] = true }, true);
        Tell("Page.startScreencast", new() { ["format"] = "jpeg", ["quality"] = 50, ["maxWidth"] = 960, ["maxHeight"] = 600 });
    }

    private static JsonObject Documents => new() { ["patterns"] = new JsonArray(new JsonObject { ["resourceType"] = "Document" }) };
    private static JsonObject Attaching => new() { ["autoAttach"] = true, ["waitForDebuggerOnStart"] = true, ["flatten"] = true };

    public async Task End()
    {
        begun++;
        var (old, was) = (socket, id);
        (socket, id, page, world, Live, latest, Loading, Address, Goal, Turn) = (null, "", "", null, "", "", false, "", "", "");
        lock (frames) { frames.Clear(); closing.Clear(); }
        foreach (var n in waiting.Keys) if (waiting.TryRemove(n, out var one)) one.TrySetException(new SignInProblem("The browser was closed."));
        turn?.TrySetResult(false);
        try { old?.Abort(); } catch (ObjectDisposedException) { }
        old?.Dispose();
        Changed?.Invoke();
        if (was.Length > 0) await Release(was);
    }

    private async Task<JsonObject> Call(string method, JsonObject? given = null, bool whole = false, string? on = null, double wait = 20)
    {
        if (socket is not { } to) throw new SignInProblem("The browser was closed.");
        var n = Interlocked.Increment(ref next);
        var all = new JsonObject { ["id"] = n, ["method"] = method, ["params"] = given ?? [] };
        if (!whole) all["sessionId"] = on ?? page;
        var one = waiting[n] = new(TaskCreationOptions.RunContinuationsAsynchronously);
        try
        {
            await sends.WaitAsync();
            try { await to.SendAsync(Encoding.UTF8.GetBytes(all.ToJsonString()), WebSocketMessageType.Text, true, default); } finally { sends.Release(); }
            return await one.Task.WaitAsync(TimeSpan.FromSeconds(wait));
        }
        catch (TimeoutException) { throw new SignInProblem("The page didn’t answer in time."); }
        catch (Exception e) when (e is WebSocketException or ObjectDisposedException or InvalidOperationException or OperationCanceledException) { throw new SignInProblem("The connection to Browserbase was lost."); }
        finally { waiting.TryRemove(n, out _); }
    }

    private async void Tell(string method, JsonObject? given = null, bool whole = false, string? on = null) { try { await Call(method, given, whole, on); } catch (SignInProblem) { } }

    private async Task Receive(ClientWebSocket from)
    {
        var (room, all) = (new byte[1 << 16], new MemoryStream());
        try
        {
            while (socket == from)
            {
                all.SetLength(0);
                WebSocketReceiveResult got;
                do
                {
                    got = await from.ReceiveAsync(room, default);
                    if (got.MessageType == WebSocketMessageType.Close) throw new WebSocketException();
                    all.Write(room, 0, got.Count);
                    if (all.Length > 48 << 20) throw new WebSocketException();
                }
                while (!got.EndOfMessage);
                if (socket == from && Json.Read(Encoding.UTF8.GetString(all.GetBuffer(), 0, (int)all.Length)) is { } said) Came(said);
            }
        }
        catch (Exception e) when (e is WebSocketException or ObjectDisposedException or OperationCanceledException or InvalidOperationException) { }
        if (socket != from) return;
        await End();
        Ended?.Invoke();
    }

    private bool Inner(string session) { lock (frames) return frames.Contains(session); }

    private void Came(JsonObject said)
    {
        if (said.Whole("id") is { } n)
        {
            if (!waiting.TryRemove(n, out var one)) return;
            if (said.Inside("error") is { } error) one.TrySetException(new SignInProblem(error.Text("message") is { Length: > 0 } m ? m : "That didn’t work.")); else one.TrySetResult(said.Inside("result") ?? []);
            return;
        }
        var (p, name, from) = (said.Inside("params") ?? [], said.Text("method"), said.Text("sessionId"));
        if (name is "Target.targetCreated" or "Target.targetInfoChanged") { Popped(p.Inside("targetInfo") ?? []); return; }
        if (name == "Target.attachedToTarget" && from.Length > 0 && (from == page || Inner(from)) && p.Text("sessionId") is { Length: > 0 } another) { _ = Met(another, p.Inside("targetInfo") ?? []); return; }
        if (Inner(from)) { if (name == "Fetch.requestPaused") _ = Stopped(p, from); return; }
        if (from != page) return;
        switch (name)
        {
            case "Page.frameNavigated":
                if (p.Inside("frame") is not { } f || f.Has("parentId")) return;
                (frame, world, Address) = (f.Text("id") is { Length: > 0 } i ? i : frame, null, f.Text("url"));
                Changed?.Invoke();
                break;
            case "Page.navigatedWithinDocument": if (p.Text("frameId") == frame) Address = p.Text("url"); break;
            case "Page.frameStartedLoading": if (p.Text("frameId") == frame) Loading = true; break;
            case "Page.frameStoppedLoading": if (p.Text("frameId") == frame) Loading = false; break;
            case "Page.javascriptDialogOpening":
                Said = p.Text("message") is { Length: > 300 } long_ ? long_[..300] : p.Text("message");
                var easy = p.Text("type") is "alert" or "beforeunload";
                if (easy || Turn.Length == 0) Tell("Page.handleJavaScriptDialog", new() { ["accept"] = easy });
                break;
            case "Page.screencastFrame":
                latest = p.Text("data");
                var number = p["sessionId"]?.DeepClone();
                _ = Task.Delay(400).ContinueWith(_ => Tell("Page.screencastFrameAck", new() { ["sessionId"] = number }), TaskScheduler.Default);
                break;
            case "Fetch.requestPaused": _ = Stopped(p, null); break;
        }
    }

    public static Way Decide(string url, string method, bool main)
    {
        const string no = "That address can’t be opened here.";
        if (!Uri.TryCreate(url, UriKind.Absolute, out var at)) return new Way.No(no);
        if (!main) return at.Scheme is "about" or "data" or "blob" || Rules.Openable(at) ? new Way.Go() : new Way.No("");
        if (url == "about:blank") return new Way.Go();
        if (!Rules.Openable(at)) return new Way.No(no);
        if (at.Scheme != "http") return new Way.Go();
        return method == "GET" && at.IsDefaultPort ? new Way.Secure(new UriBuilder(at) { Scheme = "https", Port = -1 }.Uri.AbsoluteUri) : new Way.No("That page isn’t encrypted, so it can’t be opened here.");
    }

    private async Task Met(string session, JsonObject about)
    {
        lock (frames) frames.Add(session);
        try
        {
            if (about.Text("type") == "iframe")
            {
                await Call("Fetch.enable", Documents, on: session);
                Tell("Target.setAutoAttach", Attaching, on: session);
            }
            await Call("Runtime.runIfWaitingForDebugger", on: session);
        }
        catch (SignInProblem) { }
    }

    private async Task Stopped(JsonObject p, string? on)
    {
        var (request, n) = (p.Inside("request") ?? [], p.Text("requestId"));
        var (main, url) = (on is null && p.Text("frameId") == frame, request.Text("url"));
        switch (Decide(url, request.Text("method"), main))
        {
            case Way.Go:
                var inside = Uri.TryCreate(url, UriKind.Absolute, out var u) && u.Host.Length > 0 && await Inside(u.Host);
                if (inside && main) Failed = "That address can’t be opened here.";
                Tell(inside ? "Fetch.failRequest" : "Fetch.continueRequest", inside ? new() { ["requestId"] = n, ["errorReason"] = "BlockedByClient" } : new() { ["requestId"] = n }, on: on);
                break;
            case Way.Secure s: Tell("Fetch.fulfillRequest", new() { ["requestId"] = n, ["responseCode"] = 307, ["responseHeaders"] = new JsonArray(new JsonObject { ["name"] = "Location", ["value"] = s.To }) }, on: on); break;
            case Way.No no:
                if (main) Failed = no.Why;
                Tell("Fetch.failRequest", new() { ["requestId"] = n, ["errorReason"] = "BlockedByClient" }, on: on);
                break;
        }
    }

    private static async Task<bool> Inside(string host) { try { return await Rules.LeadsInside(host).WaitAsync(TimeSpan.FromSeconds(8)); } catch (Exception e) when (e is not OutOfMemoryException) { return true; } }

    private void Popped(JsonObject t)
    {
        var (one, url) = (t.Text("targetId"), t.Text("url"));
        if (t.Text("type") != "page" || one.Length == 0 || one == target || url.Length == 0 || url == "about:blank") return;
        lock (frames) if (!closing.Add(one)) return;
        Tell("Target.closeTarget", new() { ["targetId"] = one }, true);
        if (Rules.Openable(url)) _ = Go(url);
    }

    public async Task Go(string url)
    {
        try
        {
            Loading = true;
            var why = (await Call("Page.navigate", new() { ["url"] = url }, wait: 30)).Text("errorText");
            if (why.Length > 0) { Loading = false; if (why is not ("net::ERR_ABORTED" or "net::ERR_BLOCKED_BY_CLIENT")) Failed = $"The page didn’t load: {why.Replace("net::ERR_", "").Replace('_', ' ').ToLowerInvariant()}."; }
        }
        catch (SignInProblem e) { (Failed, Loading) = (e.Message, false); }
    }

    public async Task Back()
    {
        try
        {
            var past = await Call("Page.getNavigationHistory");
            if (past.Whole("currentIndex") is > 0 and var i && past.Objects("entries").ElementAtOrDefault(i - 1)?.Whole("id") is { } entry) await Call("Page.navigateToHistoryEntry", new() { ["entryId"] = entry });
        }
        catch (SignInProblem) { }
    }

    public async Task<JsonNode?> Js(string body, JsonObject? given = null)
    {
        for (var i = 0; i < 2; i++)
            try
            {
                world ??= (await Call("Page.createIsolatedWorld", new() { ["frameId"] = frame, ["worldName"] = "eevee" })).Whole("executionContextId");
                var all = given ?? [];
                var said = await Call("Runtime.callFunctionOn", new()
                {
                    ["functionDeclaration"] = $"async function({string.Join(", ", all.Select(a => a.Key))}) {{{Script.Tools}\n{body}\n}}", ["executionContextId"] = world, ["returnByValue"] = true, ["awaitPromise"] = true, ["userGesture"] = true,
                    ["arguments"] = new JsonArray([.. all.Select(a => (JsonNode)new JsonObject { ["value"] = a.Value?.DeepClone() })]),
                });
                return said.Has("exceptionDetails") ? null : said.Inside("result")?["value"]?.DeepClone();
            }
            catch (SignInProblem) { world = null; if (socket is null) return null; }
        return null;
    }

    public async Task<string> Seen(int quality)
    {
        if (quality < 60) return Turn.Length == 0 ? latest : "";
        try { return (await Call("Page.captureScreenshot", new() { ["format"] = "jpeg", ["quality"] = quality })).Text("data"); } catch (SignInProblem) { return ""; }
    }

    public async Task<bool> HandOver(string why)
    {
        turn?.TrySetResult(false);
        var mine = turn = new(TaskCreationOptions.RunContinuationsAsynchronously);
        (Turn, Turns) = (why, Turns + 1);
        Changed?.Invoke();
        var went = await mine.Task;
        if (turn == mine) { Turn = ""; Changed?.Invoke(); }
        return went && Opened;
    }

    public void Finish(int which) { if (which == Turns) turn?.TrySetResult(true); }
    public void Dispose() { socket?.Dispose(); web.Dispose(); sends.Dispose(); }
}

public abstract record PlaceState
{
    public sealed record None : PlaceState;
    public sealed record Checking : PlaceState;
    public sealed record On(int? Minutes) : PlaceState;
    public sealed record Problem(string Why) : PlaceState;
}

public sealed class BrowsePlace
{
    private readonly ISafe safe;
    private readonly Prefs prefs;
    private readonly Uri? home;
    private Task<string>? making;

    public BrowsePlace(ISafe safe, Prefs prefs, Uri? home = null) { (this.safe, this.prefs, this.home) = (safe, prefs, home); Again(); }

    public event Action? Changed;
    public PlaceState State { get; private set; } = new PlaceState.None();
    public string? Trouble { get; private set; }
    private string Key => safe.Read("browserbase");
    public bool HasKey => State is not PlaceState.None;
    public bool Cloud { get => prefs.Yes("browsesInCloud"); set { prefs.Set("browsesInCloud", value); Changed?.Invoke(); } }
    public string Spot => !Cloud ? "mac" : Key.Length == 0 ? "cloud_without_key" : "cloud";
    public bool Stays { get => prefs.Yes("browseStays"); }

    public void Again() { State = Key.Length > 0 ? new PlaceState.On(null) : new PlaceState.None(); Changed?.Invoke(); }

    public async Task Take(string given)
    {
        Trouble = null;
        State = new PlaceState.Checking();
        Changed?.Invoke();
        try
        {
            using var one = new CloudBrowser(given, home);
            var used = await one.Minutes();
            if (given != Key) { prefs.Set("browseContext", null); if (!safe.Write("browserbase", given)) throw new SignInProblem("Windows didn’t keep the key. Try again."); }
            State = new PlaceState.On(used);
        }
        catch (SignInProblem e) { State = new PlaceState.Problem(e.Message); }
        Changed?.Invoke();
    }

    public async Task Look()
    {
        if (Key is not { Length: > 0 } key) return;
        try { using var one = new CloudBrowser(key, home); var used = await one.Minutes(); if (Key == key) { State = new PlaceState.On(used); Changed?.Invoke(); } } catch (SignInProblem) { }
    }

    public async Task Stay(bool on) { prefs.Set("browseStays", on); if (!on) await Forget(); Changed?.Invoke(); }

    private async Task<bool> Forget()
    {
        if (prefs.Text("browseContext") is not { Length: > 0 } old) return true;
        try { using var one = new CloudBrowser(Key, home); await one.Forget(old); prefs.Set("browseContext", null); return true; }
        catch (SignInProblem) { (State, Trouble) = (new PlaceState.On(null), "Your sign-ins couldn’t be deleted at Browserbase. Check your connection, then try again."); return false; }
    }

    public async Task Remove()
    {
        if (!await Forget()) { Changed?.Invoke(); return; }
        safe.Write("browserbase", "");
        prefs.Set("browsesInCloud", false);
        Again();
    }

    private async Task<string?> Context(CloudBrowser one)
    {
        if (!Stays) return null;
        if (prefs.Text("browseContext") is { Length: > 0 } have) return have;
        var mine = making ??= one.NewContext();
        try { var made = await mine; if (Stays) prefs.Set("browseContext", made); return made; } finally { if (making == mine) making = null; }
    }

    public async Task<JsonObject> Lent(bool asked)
    {
        var all = new JsonObject { ["spot"] = Spot };
        if (!asked) return all;
        var context = "";
        if (Key.Length > 0 && Stays) try { using var one = new CloudBrowser(Key, home); context = await Context(one) ?? ""; } catch (SignInProblem) { }
        (all["key"], all["context"]) = (Key, context);
        return all;
    }

    public async Task<CloudBrowser> Hire()
    {
        if (Key.Length == 0) throw new SignInProblem("Add your Browserbase key in Settings, under Tools, or browse on this PC.");
        var one = new CloudBrowser(Key, home);
        one.Context = await Context(one);
        return one;
    }
}
