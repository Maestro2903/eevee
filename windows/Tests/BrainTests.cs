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
        }
        finally
        {
            brain?.Stop();
            fake.Kill(true);
            await Task.Delay(300);
        }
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
    }
}
