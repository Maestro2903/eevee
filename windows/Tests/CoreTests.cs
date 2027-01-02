using System.Diagnostics;
using System.Net;
using System.Text.Json.Nodes;

namespace Eevee.Tests;

public sealed class Pretend(Func<HttpRequestMessage, (int Code, string Body)> answers) : HttpMessageHandler
{
    public List<string> Asked { get; } = [];
    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage ask, CancellationToken until)
    {
        await Task.Yield();
        Asked.Add($"{ask.Method} {ask.RequestUri} {string.Join(' ', ask.Headers.Select(h => $"{h.Key}={string.Join(',', h.Value)}"))}");
        var (code, body) = answers(ask);
        return new HttpResponseMessage((HttpStatusCode)code) { Content = new StringContent(body) };
    }
}

public sealed class Still : IBrain
{
    public event Action<JsonObject>? Came;
    public event Action? Ended;
    public List<JsonObject> Sent { get; } = [];
    public int Started { get; private set; }
    public Exception? Fails { get; set; }
    public Action? Closes { get; private set; }
    public string Wrote { get; private set; } = "";
    public JsonObject? Config { get; private set; }
    public Task Start(JsonObject config) { Started++; Config = config; return Fails is null ? Task.CompletedTask : Task.FromException(Fails); }
    public void Stop() { }
    public void Send(string type, JsonObject? data = null) { var all = data?.DeepClone().AsObject() ?? []; all["type"] = type; Sent.Add(all); }
    public void Write(string talk, Action ended) => (Wrote, Closes) = (talk, ended);
    public sealed class Line : ILine { public List<byte> Sent { get; } = []; public bool Closed { get; private set; } public void Send(byte[] sound) => Sent.AddRange(sound); public void Close() => Closed = true; }
    public (string Talk, Call Call, Action<byte[]> Sound, Action Hush, Action Ended, Line Line)? Spoken { get; private set; }
    public ILine Talk(string talk, Call call, Action<byte[]> sound, Action hush, Action ended) { var l = new Line(); Spoken = (talk, call, sound, hush, ended, l); return l; }
    public void Say(string json) => Came!(JsonNode.Parse(json)!.AsObject());
    public void Break() => Ended!();
    public JsonObject? Last(string type) => Sent.LastOrDefault(s => s.Text("type") == type);
}

public class CoreTests
{
    private static readonly string Claude = "sk-ant-" + new string('a', 40), Deep = string.Concat(Enumerable.Repeat("0f3a9c7e1b", 4));

    private static async Task<(Assistant It, Still Brain, KeyRing Ring)> Ready()
    {
        var safe = new Memory();
        safe.Write("claude", Claude);
        safe.Write("deepgram", Deep);
        var (brain, prefs) = (new Still(), new Prefs());
        var ring = new KeyRing(safe, prefs, new Pretend(_ => (200, """{"data":[{"id":"claude-sonnet-5-6","display_name":"Claude Sonnet 5.6"}]}""")));
        var it = new Assistant(brain, ring, prefs, (_, _) => { });
        await it.Launch();
        Assert.Equal(Setup.Ready, it.Setup);
        return (it, brain, ring);
    }

    [Fact]
    public void KeysAreKnownByTheirLook()
    {
        Assert.Equal(Service.Claude, Service.Whose(Claude));
        Assert.Equal(Service.Deepgram, Service.Whose(Deep));
        Assert.Equal(Service.OpenRouter, Service.Whose("sk-or-v1-abc"));
        Assert.Equal(Service.OpenAI, Service.Whose("sk-proj-abc"));
        Assert.Equal(Service.ElevenLabs, Service.Whose("sk_" + new string('0', 48)));
        Assert.Contains("Claude Pro", Service.Mistake("sk-ant-oat01-" + new string('a', 40), Service.Claude));
        Assert.Contains("needs a Claude one", Service.Mistake(Deep, Service.Claude));
        Assert.NotNull(Service.Mistake("sk-ant-a b" + new string('a', 40), Service.Claude));
        Assert.Null(Service.Mistake("sk-" + new string('a', 40), Service.OpenCode));
        Assert.All(Service.All, s => Assert.True(Words.IsWeb(s.Page) || s.Page.StartsWith("https://", StringComparison.Ordinal)));
    }

    [Fact]
    public void OnlySafeAddressesAreAsked()
    {
        foreach (var good in new[] { "https://ai.example/v1", "http://localhost:11434/v1", "http://192.168.1.7:1234/v1", "http://studio.local/v1", "http://172.20.0.4/v1" }) Assert.NotNull(Service.SafeAddress(good));
        foreach (var bad in new[] { "http://ai.example/v1", "http://8.8.8.8", "https://me:secret@ai.example", "https://ai.example/v1?key=1", "file:///c:/x", "http://192.168.1.7.evil.example", "http://127.0.0.1.evil.example/v1", "http://172.32.0.1", "" }) Assert.Null(Service.SafeAddress(bad));
    }

    [Fact]
    public void WhatAnAnswerToAKeyMeans()
    {
        Assert.Equal(Checked.Works, KeyCheck.Meaning(200, ""));
        Assert.Equal(Checked.NoCredit, KeyCheck.Meaning(429, """{"error":{"code":"insufficient_quota"}}"""));
        Assert.Equal(Checked.Works, KeyCheck.Meaning(429, "slow down"));
        Assert.Equal(Checked.NoCredit, KeyCheck.Meaning(400, "Your credit balance is too low"));
        Assert.Equal(Checked.Refused, KeyCheck.Meaning(400, "API key not valid"));
        Assert.Equal(Checked.Refused, KeyCheck.Meaning(401, ""));
        Assert.Equal(Checked.Unreachable, KeyCheck.Meaning(503, ""));
    }

    [Fact]
    public async Task AKeyInTheWrongBoxGoesToItsOwn()
    {
        var safe = new Memory();
        var net = new Pretend(_ => (200, "{}"));
        var ring = new KeyRing(safe, new Prefs(), net);
        await ring.Take("  " + Claude + "\r\n", Service.OpenAI);
        Assert.True(ring.Works(Service.Claude) && !ring.Works(Service.OpenAI));
        Assert.Equal(Claude, safe.Read("claude"));
        Assert.Contains("Claude", ring.Moved!.Value.Words);
        Assert.NotEqual(Service.Claude, ring.Moved!.Value.From);
        Assert.Contains("x-api-key=" + Claude, Assert.Single(net.Asked));
        Assert.DoesNotContain("x-api-key", ring.ForBrain().ToJsonString());
        ring.Forget(Service.Claude);
        Assert.False(ring.CanWrite);
        Assert.Equal("", safe.Read("claude"));
    }

    [Fact]
    public async Task ABadKeyIsNotKept()
    {
        var safe = new Memory();
        var ring = new KeyRing(safe, new Prefs(), new Pretend(_ => (401, "")));
        await ring.Take(Claude, Service.Claude);
        Assert.Contains("doesn’t know this key", Assert.IsType<KeyState.Problem>(ring.State(Service.Claude)).Why);
        Assert.Equal("", safe.Read("claude"));
    }

    [Fact]
    public async Task AnAnswerGrowsInOnePlace()
    {
        var (it, brain, _) = await Ready();
        it.Type(" What's on today? ");
        Assert.Equal("What's on today?", brain.Last("text")!.Text("text"));
        Assert.Equal("new", brain.Wrote);
        brain.Say("""{"type":"user_text","text":"What's on today?","final":true}""");
        brain.Say("""{"type":"state","state":"thinking"}""");
        brain.Say("""{"type":"eevee_text","text":"Two ","written":true}""");
        brain.Say("""{"type":"eevee_text","text":"meetings.","written":true}""");
        Assert.Equal([new What.Mine("What's on today?"), new What.Eevee("Two meetings.")], it.Moments.Select(m => m.What));
        Assert.True(it.Writing);
        brain.Say("""{"type":"card","id":"c1","kind":"approval","data":{"verb":"run","fields":{"command":"dir"},"status":"waiting"}}""");
        brain.Say("""{"type":"card","id":"c1","kind":"approval","data":{"verb":"run","fields":{"command":"dir"},"status":"done"}}""");
        Assert.Equal(3, it.Moments.Count);
        Assert.False(it.Cards["c1"].Waits);
        brain.Closes!();
        Assert.False(it.Writing);
    }

    [Fact]
    public async Task AFailedAnswerCanBeAskedAgain()
    {
        var (it, brain, _) = await Ready();
        brain.Say("""{"type":"user_text","text":"Hello","final":true}""");
        brain.Say("""{"type":"error","message":"No credit.","failed":true,"credit":"claude"}""");
        Assert.Equal(new What.Failed("No credit.", Service.Claude), it.Moments[^1].What);
        it.AskAgain();
        Assert.True(brain.Last("text")!.Yes("again"));
        Assert.DoesNotContain(it.Moments, m => m.What is What.Failed);
    }

    [Fact]
    public async Task AnOldChatIsReadAndCarriedOn()
    {
        var (it, brain, _) = await Ready();
        brain.Say("""{"type":"talks","items":[{"id":7,"title":"Lantern","started":1798800000.5},{"id":3,"title":"","started":1}],"more":false}""");
        it.Open(it.Talks[0]);
        brain.Say("""{"type":"talk","id":7,"turns":[{"who":"User","text":"Hi"},{"who":"User","text":"there"},{"who":"Eevee","text":"Hello."}],"shown":[{"id":"files","kind":"files","after":2,"data":{"items":[]}}]}""");
        Assert.Equal([new What.Mine("Hi there"), new What.Shows("files-7"), new What.Eevee("Hello.")], it.PastMoments.Select(m => m.What));
        it.Type("And now?");
        Assert.Equal(7, brain.Last("continue_talk")!.Whole("id"));
        Assert.Equal((7, "7"), (it.CurrentTalk, brain.Wrote));
        Assert.IsType<Place.Chat>(it.Place);
        Assert.Equal(3, it.Moments.Count);
        it.NewChat();
        Assert.Empty(it.Moments);
        Assert.True(it.OnNewPage);
    }

    [Fact]
    public async Task ItStartsAgainAFewTimesAndThenSaysSo()
    {
        var (it, brain, _) = await Ready();
        for (var i = 0; i < 3; i++) { brain.Break(); Assert.Equal(Setup.Ready, it.Setup); }
        brain.Break();
        Assert.Equal((Setup.Failed, 4), (it.Setup, brain.Started));
        await it.Retry();
        Assert.Equal(Setup.Ready, it.Setup);
    }

    [Fact]
    public async Task WhatTheBrainAsksIsAlwaysAnswered()
    {
        var (_, brain, _) = await Ready();
        brain.Say("""{"type":"models_wanted","id":"a"}""");
        brain.Say("""{"type":"timer","id":"b"}""");
        await Until(() => brain.Sent.Count(s => s.Text("type") == "answer") == 2);
        Assert.Contains("Claude Sonnet 5.6", brain.Sent.First(s => s.Text("id") == "a").ToJsonString());
        Assert.Contains("Windows", brain.Sent.First(s => s.Text("id") == "b").Text("error"));
    }

    [Fact]
    public void OddMessagesAreNoTrouble()
    {
        var (brain, prefs) = (new Still(), new Prefs());
        _ = new Assistant(brain, new KeyRing(new Memory(), prefs, new Pretend(_ => (500, ""))), prefs, (_, _) => { });
        foreach (var type in new[] { "state", "user_text", "eevee_text", "card", "talks", "talk", "talk_now", "talks_older", "talks_found", "memories", "spending", "model_now", "error", "keys", "room", "open_link", "notice", "nothing" })
            foreach (var rest in new[] { "", ",\"items\":5,\"id\":\"x\",\"text\":[1],\"data\":7", ",\"items\":[1,null,{}],\"id\":1e99,\"turns\":[{}],\"state\":\"99\"", ",\"id\":null,\"started\":\"x\",\"shown\":[{\"after\":-5}]" })
                brain.Say($$"""{"type":"{{type}}"{{rest}}}""");
    }

    [Fact]
    public void TextIsTakenApart()
    {
        var all = Words.Pieces("# Plan\n\nFirst **this**\nthen that.\n- one\n  - two\n1. three\n> said\n---\n```py\nx = 1\n```\n| A | B |\n|---|---|\n| 1 |");
        Assert.Equal(new Piece.Head("Plan"), all[0]);
        Assert.Equal(new Piece.Said("First **this**\nthen that."), all[1]);
        Assert.Equal([new Piece.Point("•", "one", 0), new Piece.Point("•", "two", 1), new Piece.Point("1.", "three", 0), new Piece.Quote("said"), new Piece.Line(), new Piece.Code("x = 1")], all.Skip(2).Take(6));
        Assert.Equal(["1", ""], Assert.IsType<Piece.Grid>(all[8]).Rows[0]);
        Assert.Equal([new Run("see ", Tone.Plain), new Run("this", Tone.Link, "https://a.example/x"), new Run(" and ", Tone.Plain), new Run("x_y", Tone.Code)], Words.Inline("see [this](https://a.example/x) and `x_y`"));
        foreach (var bad in new[] { "[x](http://evil.example)", "[x](javascript:alert)", "[x](https://a@evil.example)", "https://evil.example/?d=1", "www.evil.example", "[x](//evil.example)" }) Assert.DoesNotContain(Words.Inline(bad), r => r.Tone == Tone.Link);
        Assert.Equal("See this and evil.example", Words.Unlinked("See [this](https://evil.example/x) and <https://evil.example/y>"));
    }

    [Fact]
    public void HostileTextTakesNoTime()
    {
        var clock = Stopwatch.StartNew();
        foreach (var hard in new[] { "[", "[](", "![", "<https://a", "a://", "a", "*", "**a", "_", "`", "|", "[a](b" })
            foreach (var end in new[] { "", ")", "]", "\n" }) { var text = string.Concat(Enumerable.Repeat(hard, 8000)) + end; Words.Unlinked(text); Words.Inline(text); Words.Pieces(text); }
        Assert.True(clock.Elapsed.TotalSeconds < 15, $"{clock.Elapsed}");
    }

    [Fact]
    public void ModelsAreNamedShortly()
    {
        foreach (var (id, name) in new[] { ("claude-sonnet-5-6", "Sonnet 5.6"), ("anthropic/claude-haiku-5.5", "Haiku 5.5"), ("gpt-6.2-sol", "GPT-6.2 Sol"), ("openai/gpt-oss-120b", "GPT OSS 120B"), ("claude-haiku-4-5-20251001", "Haiku 4.5") }) Assert.Equal(name, Model.Short(id));
        Assert.True(Model.CanWeigh("claude-sonnet-5-6") && !Model.CanWeigh("claude-haiku-4-5"));
        var read = Model.Read("""{"data":[{"id":"models/gemini-4","context_length":1000000},{"id":"text-embedding-3"},{"id":"x","supported_parameters":["temperature"]},{"id":"y/z","pricing":{"prompt":"0.000002","completion":"0.00001"},"supported_parameters":["tools"]}]}""");
        Assert.Equal(["gemini-4", "y/z"], read.Select(m => m.Id));
        Assert.Equal("$2 in, $10 out", read[1].About);
    }

    [Fact]
    public void SettingsSurviveAndBrokenOnesDontMatter()
    {
        var file = Path.Combine(Directory.CreateTempSubdirectory("eevee").FullName, "a", "settings.json");
        new Prefs(file).Set("name", "Asha");
        Assert.Equal("Asha", new Prefs(file).Text("name"));
        File.WriteAllText(file, "{broken");
        Assert.Equal("boss", new Prefs(file).Text("callsYou", "boss"));
    }

    internal static async Task Until(Func<bool> yes, double secs = 30)
    {
        for (var clock = Stopwatch.StartNew(); !yes();) { Assert.True(clock.Elapsed.TotalSeconds < secs, "never happened"); await Task.Delay(20); }
    }
}
