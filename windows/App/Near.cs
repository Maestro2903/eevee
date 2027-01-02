using System.Text.Json.Nodes;
using Windows.Media.SpeechSynthesis;
using Windows.Storage.Streams;

namespace Eevee;

internal sealed class Near
{
    private const int Rate = 24_000;
    private readonly Assistant it;
    private readonly Ear ear;
    private string of = "";
    private Scribe? scribe;
    private Task turns = Task.CompletedTask;

    public Near(Assistant it, Ear ear)
    {
        (this.it, this.ear) = (it, ear);
        try { it.Near = [.. SpeechSynthesizer.AllVoices.Where(v => v.Language.StartsWith("en", StringComparison.OrdinalIgnoreCase)).OrderByDescending(v => v.Language == it.English).ThenBy(v => v.DisplayName).Select(v => new VoiceChoice("windows." + v.DisplayName, v.DisplayName.Replace("Microsoft ", ""), Where(v.Language)))]; }
        catch (Exception e) when (e is not OutOfMemoryException) { }
        it.Answer("speak_out", async e => new JsonObject { ["audio"] = Convert.ToBase64String(await Say(e.Text("text"), e.Text("voice"))) });
        it.Others += Heard;
    }

    private static string Where(string language) { try { return new System.Globalization.RegionInfo(language).EnglishName; } catch (ArgumentException) { return language; } }

    private void Heard(JsonObject e)
    {
        var id = e.Text("of");
        switch (e.Text("type"))
        {
            case "hear":
                if (id.Length == 0) return;
                if (id != of) { scribe?.Drop(); of = id; scribe = Listen(id); }
                try { scribe?.Hear(Convert.FromBase64String(e.Text("audio"))); } catch (FormatException) { }
                break;
            case "hear_out":
                if (id != of || scribe is not { } old) return;
                scribe = Listen(id);
                turns = Out(turns, old, id);
                break;
            case "hear_end": if (id == of) { scribe?.Drop(); (scribe, of) = (null, ""); } break;
        }
    }

    private async Task Out(Task before, Scribe old, string id)
    {
        await before;
        old.Finish();
        var text = await Task.WhenAny(old.Said, Task.Delay(3000)) == old.Said && old.Said.IsCompletedSuccessfully ? old.Said.Result : "";
        if (of != id) return;
        if (text.Length > 0) Tell(id, text, true);
        it.Signal("heard", new JsonObject { ["of"] = id, ["out"] = true });
    }

    private void Tell(string id, string text, bool final) => it.Signal("heard", new JsonObject { ["of"] = id, ["text"] = text, ["final"] = final });

    private Scribe Listen(string id)
    {
        var mine = new Scribe();
        var line = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
        mine.Words += text => line.TryEnqueue(() => { if (scribe == mine && text.Length > 0) Tell(id, text, false); });
        _ = Begin();
        return mine;
        async Task Begin()
        {
            try { mine.Begin(await ear.Model()); }
            catch (Exception e) when (e is not OutOfMemoryException) { if (of == id) it.Signal("heard", new JsonObject { ["of"] = id, ["problem"] = "listening stopped" }); }
        }
    }

    public static async Task<byte[]> Say(string text, string voice)
    {
        using var makes = new SpeechSynthesizer();
        if (SpeechSynthesizer.AllVoices.FirstOrDefault(v => "windows." + v.DisplayName == voice) is { } one) makes.Voice = one;
        (makes.Options.AppendedSilence, makes.Options.PunctuationSilence) = (SpeechAppendedSilence.Min, SpeechPunctuationSilence.Default);
        using var made = await makes.SynthesizeTextToStreamAsync(text);
        using var reads = new DataReader(made);
        var all = new byte[made.Size];
        await reads.LoadAsync((uint)made.Size);
        reads.ReadBytes(all);
        return Pcm.Wav(all) is { } wav ? Pcm.At(wav.Sound, wav.Rate, Rate) : [];
    }
}
