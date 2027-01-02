using System.Collections.Concurrent;
using System.Diagnostics;

namespace Eevee.Tests;

public sealed class BrainTests
{
    private static string Repo([System.Runtime.CompilerServices.CallerFilePath] string here = "") => Path.GetFullPath(Path.Combine(Path.GetDirectoryName(here)!, "..", ".."));

    [Fact]
    public async Task TheRealBrainAnswersWhatIsTyped()
    {
        var brainFolder = Path.Combine(Repo(), "brain");
        var python = new[] { Path.Combine(brainFolder, ".venv", "Scripts", "python.exe"), Path.Combine(brainFolder, ".venv", "bin", "python") }.FirstOrDefault(File.Exists);
        if (python is null) { Assert.Null(Environment.GetEnvironmentVariable("EEVEE_NEEDS_BRAIN")); return; }
        var place = Directory.CreateTempSubdirectory("eevee").FullName;
        using var fake = Process.Start(new ProcessStartInfo(python, ["tests/standins.py"]) { WorkingDirectory = brainFolder, UseShellExecute = false, CreateNoWindow = true })!;
        var turns = new BlockingCollection<Action>();
        var life = new Thread(() => { foreach (var one in turns.GetConsumingEnumerable()) one(); }) { IsBackground = true };
        life.Start();
        Brain? brain = null;
        try
        {
            brain = new Brain(python, brainFolder, Path.Combine(place, "brain.log"), turns.Add, "tests/demo_brain.py", new Dictionary<string, string> { ["EEVEE_DEMO"] = "1" });
            var safe = new Memory();
            safe.Write("claude", "good");
            safe.Write("deepgram", "good");
            var prefs = new Prefs();
            var it = new Assistant(new Demo(brain, place), new KeyRing(safe, prefs), prefs, (_, _) => { });
            turns.Add(() => _ = it.Launch());
            await CoreTests.Until(() => it.Setup is Setup.Ready or Setup.Failed, 90);
            Assert.True(it.Setup == Setup.Ready, it.Why);
            turns.Add(() => it.Type("What's the weather in Tokyo?"));
            await CoreTests.Until(() => it.Moments.Any(m => m.What is What.Eevee e && e.Text.Contains("nine degrees", StringComparison.Ordinal)), 60);
            Assert.Equal(new What.Mine("What's the weather in Tokyo?"), it.Moments[0].What);
            Assert.Contains(it.Cards.Values, c => c.Kind == "search" && c.Data.Text("status") == "done");
            turns.Add(() => it.Type("tidy my desktop"));
            await CoreTests.Until(() => it.Cards.Values.Any(c => c.Waits), 60);
            var card = it.Cards.Values.Single(c => c.Waits);
            turns.Add(() => it.Approve(card.Id, card.Data.Inside("fields")!.ToDictionary(f => f.Key, f => f.Value!.GetValue<string>())));
            await CoreTests.Until(() => it.Cards[card.Id].Data.Text("note") == "tidy-42", 60);
            brain.Send("sleep");
            await CoreTests.Until(() => it.Talks.Count == 1, 60);
            Assert.False(it.Writing);

            var said = Path.Combine(place, "said.pcm");
            using (var makes = Process.Start(new ProcessStartInfo(python, ["-c", "import sys; sys.path.insert(0, 'tests'); from standins import speak; open(sys.argv[1], 'wb').write(speak('Eevee, are you there?', 16000))", said]) { WorkingDirectory = brainFolder, UseShellExecute = false, CreateNoWindow = true })!) await makes.WaitForExitAsync();
            var room = new Room();
            turns.Add(() => { it.Use(room, room); it.NewChat(); it.Toggle(); });
            await CoreTests.Until(() => it.Talking, 10);
            var all = (await File.ReadAllBytesAsync(said)).Concat(new byte[64_000]).ToArray();
            for (var (i, clock) = (0, Stopwatch.StartNew()); i < all.Length; i += 640) { room.Push(all[i..Math.Min(i + 640, all.Length)]); var ahead = i / 32.0 - clock.ElapsedMilliseconds; if (ahead > 15) await Task.Delay((int)ahead); }
            await CoreTests.Until(() => it.Moments.Any(m => m.What is What.Mine) && it.Moments.Any(m => m.What is What.Eevee) && room.Came > 24_000, 60);
            turns.Add(it.EndTalk);
            await CoreTests.Until(() => !it.Talking && it.Phase == Phase.Asleep, 30);
        }
        finally
        {
            brain?.Stop();
            fake.Kill(true);
            await Task.Delay(300);
        }
    }

    private sealed class Room : ISound, IEar
    {
        private int came;
        public int Came => came;
        public event Action<byte[]>? Heard;
        public event Action<string>? Lost { add { } remove { } }
        public event Action<Call>? Called { add { } remove { } }
        public event Action<bool>? Hinted { add { } remove { } }
        public event Action? Failed { add { } remove { } }
        public double SpeaksFor => 0;
        public double Level => 0;
        public bool Here => false;
        public Task Listen(bool talking) => Task.CompletedTask;
        public void Push(byte[] sound) => Heard!(sound);
        public void End() { }
        public void Speak(byte[] sound) => Interlocked.Add(ref came, sound.Length);
        public void Say(string text, string language) { }
        public void Hush() { }
        public Task Start() => Task.CompletedTask;
        public void Hear(byte[] sound) { }
        public void Stop() { }
    }

    private sealed class Demo(Brain brain, string place) : IBrain
    {
        public event Action<System.Text.Json.Nodes.JsonObject>? Came { add => brain.Came += value; remove => brain.Came -= value; }
        public event Action? Ended { add => brain.Ended += value; remove => brain.Ended -= value; }
        public Task Start(System.Text.Json.Nodes.JsonObject config)
        {
            foreach (var n in new[] { "deepgram_http", "anthropic_url", "spotify_api", "spotify_accounts" }) config[n] = "http://127.0.0.1:8791";
            config["deepgram_ws"] = "ws://127.0.0.1:8791";
            config["data_dir"] = Path.Combine(place, "data");
            config["folder"] = Path.Combine(place, "Eevee");
            return brain.Start(config);
        }
        public void Stop() => brain.Stop();
        public void Send(string type, System.Text.Json.Nodes.JsonObject? data = null) => brain.Send(type, data);
        public void Write(string talk, Action ended) => brain.Write(talk, ended);
        public ILine Talk(string talk, Call call, Action<byte[]> sound, Action hush, Action ended) => brain.Talk(talk, call, sound, hush, ended);
    }
}
