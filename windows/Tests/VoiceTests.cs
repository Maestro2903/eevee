using Xunit;

namespace Eevee.Tests;

public class VoiceTests
{
    private sealed class Room : ISound, IEar
    {
        public event Action<byte[]>? Heard;
        public event Action<string>? Lost;
        public event Action<Call>? Called;
        public event Action<bool>? Hinted;
        public event Action? Failed;
        public double SpeaksFor => 0;
        public double Level => 0.5;
        public bool Here { get; set; } = true;
        public List<string> Did { get; } = [];
        public Exception? Fails { get; set; }
        public Task Listen(bool talking) { Did.Add(talking ? "talks" : "waits"); return Fails is null ? Task.CompletedTask : Task.FromException(Fails); }
        public void End() => Did.Add("off");
        public void Speak(byte[] sound) => Did.Add($"plays {sound.Length}");
        public void Say(string text, string language) => Did.Add("says " + text);
        public void Hush() => Did.Add("hush");
        public Task Start() { Did.Add("ear"); return Task.CompletedTask; }
        public void Hear(byte[] sound) { }
        public void Stop() => Did.Add("deaf");
        public void Sound(int secs, byte value = 1) { for (var i = 0; i < secs * 10; i++) { var s = new byte[3200]; Array.Fill(s, value); Heard!(s); } }
        public void Call(Call call) => Called!(call);
        public void Hint(bool on) => Hinted!(on);
        public void Lose(string why) => Lost!(why);
        public void Fail() => Failed!();
    }

    private sealed class Clock { public DateTime Now = new(2027, 1, 2, 10, 0, 0, DateTimeKind.Utc); public List<(TimeSpan After, Action Act)> Later { get; } = []; public void Run() { var all = Later.ToList(); Later.Clear(); foreach (var (_, act) in all) act(); } }

    private static async Task<(Assistant It, Still Brain, Room Room, Clock Clock)> Ready(bool voice = true)
    {
        var (safe, brain, prefs, room, clock) = (new Memory(), new Still(), new Prefs(), new Room(), new Clock());
        safe.Write("claude", "sk-ant-" + new string('a', 40));
        if (voice) safe.Write("deepgram", new string('a', 40));
        var it = new Assistant(brain, new KeyRing(safe, prefs), prefs, (after, act) => clock.Later.Add((after, act))) { Now = () => clock.Now };
        it.Use(room, room);
        await it.Launch();
        return (it, brain, room, clock);
    }

    [Fact]
    public async Task DictatedWordsGoNowhereElse()
    {
        var (it, brain, room, _) = await Ready();
        room.Sound(2, 1);
        var heard = 0;
        await it.Dictate(s => heard += s.Length);
        Assert.True(it.Dictating && !it.Ready);
        room.Sound(3, 7);
        room.Call(Call.Yes);
        it.Toggle();
        await it.Listen();
        Assert.True(heard == 96_000 && brain.Spoken is null && !it.Ready, $"{heard}");
        it.Undictate();
        Assert.True(it.Ready && !it.Dictating);
        room.Sound(1, 2);
        room.Call(Call.Yes);
        Assert.DoesNotContain((byte)7, brain.Spoken!.Value.Line.Sent);
    }

    [Fact]
    public async Task AnAnswerIsReadAloudAndEveesOwnVoiceIsNoCall()
    {
        var (it, brain, room, clock) = await Ready();
        static string Wave(int samples) { var w = new byte[44 + samples * 2]; System.Text.Encoding.ASCII.GetBytes("RIFF").CopyTo(w, 0); System.Text.Encoding.ASCII.GetBytes("WAVEfmt ").CopyTo(w, 8); w[16] = 16; w[20] = 1; w[22] = 1; BitConverter.GetBytes(24_000).CopyTo(w, 24); BitConverter.GetBytes(48_000).CopyTo(w, 28); w[32] = 2; w[34] = 16; System.Text.Encoding.ASCII.GetBytes("data").CopyTo(w, 36); BitConverter.GetBytes(samples * 2).CopyTo(w, 40); return Convert.ToBase64String(w); }
        it.ReadAloud("Hello there.");
        var id = brain.Last("read_aloud")!.Text("id");
        brain.Say("""{"type":"read_out","of":"old","audio":"","last":true}""");
        Assert.Equal("Hello there.", it.Reading);
        brain.Say($$"""{"type":"read_out","of":"{{id}}","audio":"{{Wave(2400)}}","last":false}""");
        brain.Say($$"""{"type":"read_out","of":"{{id}}","audio":"{{Wave(1200)}}","last":true}""");
        Assert.Equal(2, room.Did.Count(d => d.StartsWith("plays")));
        clock.Run();
        Assert.Null(it.Reading);
        it.ReadAloud("Again.");
        it.ReadAloud("Again.");
        Assert.True(it.Reading is null && room.Did.Contains("hush"));
    }

    [Fact]
    public async Task ABackupIsSavedAndBroughtBack()
    {
        var (it, brain, _, _) = await Ready();
        it.SaveBackup("C:\\b.eeveebackup", "longenough");
        var id = brain.Last("back_up")!.Text("id");
        brain.Say("""{"type":"backed_up","id":"other","size":5}""");
        Assert.IsType<BackupState.Busy>(it.Backup);
        brain.Say($$"""{"type":"backed_up","id":"{{id}}","size":2500000}""");
        Assert.StartsWith("2", ((BackupState.Saved)it.Backup).Size);
        it.OpenBackup("C:\\b.eeveebackup", "longenough");
        id = brain.Last("restore_backup")!.Text("id");
        brain.Say($$$"""{"type":"backed_up","id":"{{{id}}}","added":{"chats":2,"facts":1,"skills":3,"settings":{"name":"Sam","odd":1} } }""");
        Assert.Equal("Added 2 chats, 1 fact and 3 skills. Quit and open Eevee again for its settings.", ((BackupState.Back)it.Backup).What);
    }

    [Fact]
    public async Task DictatingEndsATalkAndGivesTheMicrophoneBack()
    {
        var (it, _, room, _) = await Ready();
        it.Speak(Call.No);
        Assert.True(it.Talking);
        await it.Dictate(_ => { });
        Assert.True(!it.Talking && it.Dictating);
        string? why = null;
        it.DictationLost += w => { why = w; it.Undictate(); };
        room.Lose("No microphone was found.");
        Assert.True(why is not null && !it.Dictating);
        room.Fails = new IOException("busy");
        await Assert.ThrowsAsync<IOException>(() => it.Dictate(_ => { }));
        Assert.False(it.Dictating);
    }

    [Fact]
    public async Task ItsNameBeginsATalkWithWhatWasJustSaid()
    {
        var (it, brain, room, clock) = await Ready();
        Assert.True(it.Ready && room.Did.SequenceEqual(["waits", "ear"]), string.Join(",", room.Did));
        room.Sound(5, 1);
        room.Hint(true);
        room.Sound(1, 2);
        room.Call(Call.Maybe);
        var (talk, call, _, _, ended, line) = brain.Spoken!.Value;
        Assert.Equal(("new", Call.Maybe), (talk, call));
        Assert.Equal((64_000, 32_000), (line.Sent.Count(b => b == 1), line.Sent.Count(b => b == 2)));
        Assert.True(it.Talking && !it.Ready && it.Phase == Phase.Listening && !it.Overlaid && room.Did[^1] == "talks");
        room.Sound(1, 3);
        it.Muted = true;
        room.Sound(1, 4);
        Assert.True(line.Sent.Count(b => b == 3) == 32_000 && line.Sent.Count(b => b == 4) == 0 && line.Sent.Count(b => b == 0) == 32_000);
        brain.Spoken.Value.Sound(new byte[10]);
        brain.Spoken.Value.Hush();
        Assert.Equal(["plays 10", "hush"], room.Did[^2..]);
        brain.Say("""{"type":"user_text","text":"what's up","final":true}""");
        brain.Say("""{"type":"state","state":"asleep"}""");
        Assert.Equal(Phase.Listening, it.Phase);
        ended();
        Assert.True(!it.Talking && line.Closed && it.Phase == Phase.Asleep && !it.Muted);
        clock.Run();
        Assert.True(it.Ready);
        room.Call(Call.Yes);
        Assert.False(it.Talking);
        clock.Now += TimeSpan.FromSeconds(2);
        room.Call(Call.Yes);
        Assert.True(it.Talking);
    }

    [Fact]
    public async Task OutsideItsWindowItFloatsAndGoesAgain()
    {
        var (it, brain, _, clock) = await Ready();
        it.InWindow = () => false;
        it.Toggle();
        Assert.True(it.Overlaid && it.Shown && brain.Spoken!.Value.Talk == "");
        brain.Say("""{"type":"eevee_text","text":"Nine degrees."}""");
        Assert.Equal("Nine degrees.", it.Caption);
        brain.Say("""{"type":"card","id":"t","kind":"timer","data":{}}""");
        brain.Say("""{"type":"card","id":"v","kind":"show","data":{}}""");
        brain.Say("""{"type":"card","id":"a","kind":"approval","data":{"status":"waiting"}}""");
        Assert.Equal(["a", "v", "t"], it.Floating);
        it.Toggle();
        Assert.NotNull(brain.Last("sleep"));
        brain.Spoken.Value.Ended();
        Assert.True(!it.Overlaid && it.Shown && it.Floating.Count == 3);
        clock.Run();
        Assert.Equal(["a", "v"], it.Floating);
        it.PutDown("v");
        brain.Say("""{"type":"card_removed","id":"a"}""");
        Assert.False(it.Shown);
    }

    [Fact]
    public async Task WithoutAVoiceKeyItOnlyWrites()
    {
        var (it, brain, room, _) = await Ready(false);
        it.Toggle();
        Assert.True(!it.Talking && !it.CanTalk && !it.Ready && brain.Spoken is null && it.Notice!.Contains("Deepgram") && !room.Did.Contains("waits"));
        Assert.True(it.Type("hello") && brain.Wrote == "new");
    }

    [Fact]
    public async Task ALostMicrophoneIsSaidAndTriedAgain()
    {
        var (it, brain, room, clock) = await Ready();
        room.Fails = new IOException("No microphone was found.");
        room.Lose("The microphone is gone.");
        Assert.True(!it.Ready && it.Deaf == "The microphone is gone.");
        clock.Run();
        Assert.Equal("No microphone was found.", it.Deaf);
        it.Toggle();
        Assert.Equal("No microphone was found.", it.Notice);
        Assert.NotNull(brain.Last("sleep"));
        brain.Spoken!.Value.Ended();
        room.Fails = null;
        clock.Run();
        Assert.True(it.Ready && it.Deaf is null);
        it.Wakes = false;
        Assert.True(!it.Ready && room.Did[^1] == "off");
    }

    [Fact]
    public async Task AQuestionTypedWhileTheOldChatClosesIsStillAnswered()
    {
        var (it, brain, _, _) = await Ready();
        it.Type("one");
        var first = brain.Closes!;
        brain.Say("""{"type":"state","state":"thinking"}""");
        it.NewChat();
        it.Type("two");
        Assert.Same(first, brain.Closes);
        first();
        Assert.NotSame(first, brain.Closes);
        var second = brain.Closes!;
        brain.Say("""{"type":"state","state":"thinking"}""");
        second();
        Assert.Same(second, brain.Closes);
    }

    [Fact]
    public async Task TypingWhileTalkingGoesIntoTheSameTalk()
    {
        var (it, brain, _, _) = await Ready();
        it.Toggle();
        Assert.True(it.Type("and this") && brain.Wrote == "" && brain.Last("text") is not null);
        brain.Break();
        Assert.False(it.Talking);
    }
}
