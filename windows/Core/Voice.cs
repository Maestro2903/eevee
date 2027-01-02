namespace Eevee;

public interface ILine
{
    void Send(byte[] sound);
    void Close();
}

public interface ISound
{
    event Action<byte[]>? Heard;
    event Action<string>? Lost;
    double SpeaksFor { get; }
    double Level { get; }
    Task Listen(bool talking);
    void End();
    void Speak(byte[] sound);
    void Say(string text, string language);
    void Hush();
}

public interface IEar
{
    event Action<Call>? Called;
    event Action<bool>? Hinted;
    event Action? Failed;
    bool Here { get; }
    Task Start();
    void Hear(byte[] sound);
    void Stop();
}

public sealed class Uplink
{
    private const int Second = 32_000, Most = Second * 10, Piece = 3200;
    private readonly Lock one = new();
    private readonly List<byte> recent = [];
    private int? hinted;
    private ILine? line;
    private bool muted;

    public bool Muted { get { lock (one) return muted; } set { lock (one) muted = value; } }

    public void Push(byte[] sound)
    {
        lock (one)
        {
            if (line is not null) { line.Send(muted ? new byte[sound.Length] : sound); return; }
            recent.AddRange(sound);
            if (recent.Count <= Most + Second) return;
            var gone = recent.Count - Most;
            recent.RemoveRange(0, gone);
            hinted = hinted is int h ? Math.Max(0, h - gone) : null;
        }
    }

    public void Hint(bool on) { lock (one) hinted = on ? hinted ?? recent.Count : null; }

    public void Open(ILine to, bool withRecent)
    {
        lock (one)
        {
            if (withRecent)
                for (var i = Math.Max(0, (hinted ?? recent.Count) - Second * 2); i < recent.Count; i += Piece) to.Send([.. recent.GetRange(i, Math.Min(Piece, recent.Count - i))]);
            recent.Clear();
            (hinted, line, muted) = (null, to, false);
        }
    }

    public void Close() { lock (one) (line, muted) = (null, false); }
    public void Forget() { lock (one) { recent.Clear(); hinted = null; } }
}

public sealed partial class Assistant
{
    private ISound? sound;
    private IEar? ear;
    private readonly Uplink uplink = new();
    private ILine? line;
    private DateTime ended = DateTime.MinValue;
    private bool bye, hears, turning, again;
    private int clearing, deaf;
    private List<string> floating = [];

    public Func<bool> InWindow { get; set; } = () => true;
    public Func<DateTime> Now { get; set; } = () => DateTime.UtcNow;
    public bool Talking => line is not null;
    public bool Ready { get; private set; }
    public bool Overlaid { get; private set; }
    public bool Shown => Overlaid || floating.Count > 0 || Using.Length > 0 || Teaching.Length > 0;
    public string Teaching { get; private set; } = "";
    public void Teach(string what) { if (Teaching == what) return; Teaching = what; Say(Part.Voice); }
    public string Using { get; private set; } = "";
    public void Uses(string app) { Using = app; Say(Part.Voice); }
    public string Caption { get; private set; } = "";
    public string? Deaf { get; private set; }
    public IReadOnlyList<string> Floating => floating;
    public double Level => line is null || Muted ? 0 : sound?.Level ?? 0;
    public bool Muted { get => uplink.Muted; set { uplink.Muted = value; Say(Part.Voice); } }
    public bool CanTalk => sound is not null && Ring.Works(Ring.Speech);
    public bool Wakes { get => prefs.Yes("wake", true); set { prefs.Set("wake", value); _ = Listen(); Say(Part.Voice); } }
    public bool CanWake => ear?.Here == true;

    public void Use(ISound sound, IEar ear)
    {
        (this.sound, this.ear) = (sound, ear);
        sound.Heard += s => { if (dictates is { } to) { to(s); return; } ear.Hear(s); uplink.Push(s); };
        sound.Lost += why => main(() => { DictationLost?.Invoke(why); hears = false; Ready = false; Deaf = why; if (line is not null) EndTalk(); Say(Part.Voice); HearLater(); });
        ear.Called += c => main(() => Called(c));
        ear.Hinted += on => uplink.Hint(on);
        ear.Failed += () => main(() => { Ready = false; Say(Part.Voice); HearLater(); });
    }

    private volatile Action<byte[]>? dictates;
    public bool Dictating => dictates is not null;
    public event Action<string>? DictationLost;
    public double Loud => sound?.Level ?? 0;

    public async Task Dictate(Action<byte[]> to)
    {
        if (sound is null || ear is null) throw new IOException("No microphone was found.");
        if (line is not null) { brain.Send("sleep"); Ended(); }
        sound.Hush();
        dictates = to;
        ear.Stop();
        uplink.Forget();
        Ready = false;
        Say(Part.Voice);
        try { await sound.Listen(false); } catch { if (dictates == to) Undictate(); throw; }
        if (dictates is null) _ = Listen();
    }

    public void Undictate()
    {
        if (dictates is null) return;
        dictates = null;
        uplink.Forget();
        _ = Listen();
    }

    private void HearLater()
    {
        var wait = TimeSpan.FromSeconds(Math.Min(60, 2 << Math.Min(deaf++, 5)));
        later(wait, () => { if (line is null && !Ready) _ = Listen(); });
    }

    public async Task Listen()
    {
        if (sound is null || ear is null) return;
        if (turning) { again = true; return; }
        turning = true;
        try
        {
            do
            {
                again = false;
                if (line is not null || Dictating) break;
                LeftToOthers = SharesMic && Wakes && Setup == Setup.Ready && OthersListen();
                if (LeftToOthers) later(TimeSpan.FromSeconds(5), () => { if (LeftToOthers && line is null && !Dictating) _ = Listen(); });
                if (Setup != Setup.Ready || !CanTalk || !Wakes || !ear.Here || LeftToOthers) { ear.Stop(); sound.End(); uplink.Forget(); (Ready, hears) = (false, false); continue; }
                try
                {
                    await sound.Listen(false);
                    hears = true;
                    if (line is not null || Dictating) break;
                    await ear.Start();
                    if (line is not null || Dictating) { ear.Stop(); break; }
                    (Ready, Deaf, deaf) = (true, null, 0);
                }
                catch (Exception e) when (e is IOException or InvalidOperationException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException)
                {
                    (Ready, hears, Deaf) = (false, false, e.Message);
                    HearLater();
                }
            }
            while (again);
        }
        finally { turning = false; }
        Say(Part.Voice);
    }

    private void Called(Call call)
    {
        if (line is not null || Dictating || !Wakes || call == Call.No || Reading is not null && (sound?.SpeaksFor ?? 0) > 0) return;
        if (Now() - ended < TimeSpan.FromSeconds(1.2)) { _ = Listen(); return; }
        Speak(call);
    }

    public void Toggle() { if (line is null) Speak(Call.No); else EndTalk(); }

    public void Speak(Call call)
    {
        if (Setup != Setup.Ready || launching || line is not null || Dictating || sound is null || NoKeys()) return;
        if (!CanTalk) { Report($"Talking needs a {Ring.Speech.Name} key. Add it in Settings."); return; }
        var inside = InWindow();
        if (inside && Place is Place.Past p) CarryOn(p.Id);
        ear?.Stop();
        sound.Hush();
        (Reading, readingAs) = (null, "");
        ILine? mine = null;
        mine = brain.Talk(OnNewPage && inside ? "new" : inside ? CurrentTalk?.ToString() ?? "" : "", call, s => sound.Speak(s), sound.Hush, () => { if (line == mine) Ended(); });
        line = mine;
        uplink.Open(mine, call != Call.No);
        (this.mine, before, hers, Ready, Phase, Overlaid, Caption, bye) = (null, "", null, false, Phase.Listening, !inside, "", false);
        if (inside) Place = new Place.Chat();
        clearing++;
        _ = Converse(mine);
        Say(Part.Voice | Part.Phase | Part.Place | Part.Chat);
    }

    private async Task Converse(ILine mine)
    {
        try { await sound!.Listen(true); hears = true; Deaf = null; }
        catch (Exception e) when (e is IOException or InvalidOperationException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException)
        {
            if (line != mine) return;
            Deaf = e.Message;
            EndTalk();
            Report(e.Message);
        }
    }

    public void EndTalk()
    {
        if (line is not { } now) { Clear(0); return; }
        sound?.Hush();
        brain.Send("sleep");
        later(TimeSpan.FromSeconds(4), () => { if (line == now) Ended(); });
    }

    private void Ended()
    {
        uplink.Close();
        line?.Close();
        (line, ended, Phase, this.mine, Caption) = (null, Now(), Phase.Asleep, null, "");
        if (Overlaid || floating.Count > 0) Clear(bye ? 0.4 : 20);
        (bye, Overlaid) = (false, false);
        Say(Part.Voice | Part.Phase | Part.Chat);
        later(TimeSpan.FromSeconds((sound?.SpeaksFor ?? 0) + 0.1), () => _ = Listen());
    }

    private void Clear(double seconds)
    {
        var turn = ++clearing;
        void Go()
        {
            if (turn != clearing) return;
            floating = [.. floating.Where(Lasts)];
            Say(Part.Voice);
        }
        if (seconds <= 0) Go(); else later(TimeSpan.FromSeconds(seconds), Go);
    }

    private bool Lasts(string id) => cards.GetValueOrDefault(id) is { } c && (c.Waits || c.Looked || pinned.Contains(id));

    private readonly HashSet<string> pinned = [];
    public bool Pinned(string id) => pinned.Contains(id);
    public void PinCard(string id) { if (!pinned.Remove(id)) pinned.Add(id); }
    public void Hold(bool on) { if (on) clearing++; else if (line is null && floating.Any(f => !Lasts(f))) Clear(6); }

    private void Float(Card card)
    {
        if (!(card.Waits && !InWindow() || card.Kind == "reply" && !InWindow() || Overlaid && card.Kind is not ("app" or "music")))
        {
            if (!floating.Contains(card.Id)) return;
            if (line is null && !card.Waits && !card.Looked) Clear(6);
            Say(Part.Voice);
            return;
        }
        if (!floating.Contains(card.Id)) floating = [card.Id, .. floating.Take(3)];
        if (!Overlaid) clearing++;
        Say(Part.Voice);
    }

    public void PutDown(string id)
    {
        pinned.Remove(id);
        floating = [.. floating.Where(f => f != id)];
        Say(Part.Voice);
    }

    public void CameIn()
    {
        if (!Shown && !Overlaid) return;
        (Overlaid, floating) = (false, []);
        if (line is not null) Place = new Place.Chat();
        Say(Part.Voice | Part.Place);
    }

    public void WentOut()
    {
        if (line is null || Overlaid) return;
        Overlaid = true;
        clearing++;
        Say(Part.Voice);
    }

    private IReadOnlyList<VoiceChoice> eleven = [];
    public IReadOnlyList<VoiceChoice> Near { get; set; } = [];
    public IReadOnlyList<VoiceChoice> Voices => Ring.Speech == Service.ThisPC ? Near : Ring.Speech == Service.ElevenLabs ? eleven.Any(v => v.Id == Voice) ? eleven : [new(Voice, "Your voice", ""), .. eleven] : VoiceChoice.Deepgram;

    public async Task LoadVoices()
    {
        if (!Ring.Works(Service.ElevenLabs) || eleven.Count > 0) return;
        try { eleven = VoiceChoice.Read(await Ring.Ask(Service.ElevenLabs, "https://api.elevenlabs.io/v1/voices")); Say(Part.Model); }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { }
    }

    private void Goodbye() { bye = true; floating = [.. floating.Where(Lasts)]; Clear(0); }
}

public sealed record VoiceChoice(string Id, string Name, string About)
{
    public static readonly IReadOnlyList<VoiceChoice> Deepgram =
    [
        new("aura-2-thalia-en", "Thalia", "American, energetic"), new("aura-2-draco-en", "Draco", "British, warm, male"), new("aura-2-athena-en", "Athena", "American, calm"),
        new("aura-2-pandora-en", "Pandora", "British, calm"), new("aura-2-theia-en", "Theia", "Australian, expressive"), new("aura-2-orion-en", "Orion", "American, calm, male"),
    ];

    public static IReadOnlyList<VoiceChoice> Read(string json) => [.. (Json.Read(json)?.Objects("voices") ?? []).Where(v => v.Text("voice_id").Length > 0 && v.Text("name").Length > 0).Select(v =>
    {
        var halves = v.Text("name").Split(" - ", 2);
        return new VoiceChoice(v.Text("voice_id"), halves[0], halves.Length > 1 ? halves[1] : v.Inside("labels")?.Text("accent") ?? "");
    })];
}
