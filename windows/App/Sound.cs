using NAudio.CoreAudioApi;
using NAudio.Wave;
using Windows.Media.SpeechSynthesis;
using Windows.Storage.Streams;

namespace Eevee;

internal sealed partial class Sound : ISound
{
    private sealed class Voice(Playback from) : IWaveProvider
    {
        public WaveFormat WaveFormat { get; } = WaveFormat.CreateIeeeFloatWaveFormat(Playback.Rate, 1);
        public int Read(Span<byte> to) { from.Render(System.Runtime.InteropServices.MemoryMarshal.Cast<byte, float>(to)); return to.Length; }
    }

    private readonly SemaphoreSlim turn = new(1, 1);
    private readonly Playback playback = new(0.12);
    private WasapiRecorder? mic;
    private WasapiPlayer? speaker;
    private bool talking;
    private double level;

    public event Action<byte[]>? Heard;
    public event Action<string>? Lost;
    public double SpeaksFor => playback.SpeaksFor;
    public double Level => level;

    public async Task Listen(bool talks)
    {
        await turn.WaitAsync();
        try
        {
            if (mic is not null && talking == talks) return;
            var old = mic;
            WasapiRecorder? now = null;
            try
            {
                var asks = new WasapiRecorderBuilder().WithDefaultDeviceStreamRouting().WithFormat(new WaveFormat(16_000, 16, 1)).WithBufferLength(80);
                if (talks) asks = asks.WithCommunicationsMode();
                now = await asks.BuildAsync();
                var mine = now;
                now.DataAvailable += (bytes, flags, _, _) => Came(mine, bytes, flags.HasFlag(AudioClientBufferFlags.Silent));
                now.RecordingStopped += (_, e) => { if (mic == mine && e.Exception is not null) { mic = null; Lost?.Invoke(Why(e.Exception)); } };
                now.StartRecording();
            }
            catch (Exception e)
            {
                now?.Dispose();
                throw new IOException(Why(e), e);
            }
            (mic, talking) = (now, talks);
            old?.Dispose();
            if (talks) await Play();
        }
        finally { turn.Release(); }
    }

    private static string Why(Exception e) => (uint)e.HResult switch
    {
        0x80070005 => "Windows doesn’t let desktop apps use the microphone. Turn it on in Windows Settings > Privacy & security > Microphone.",
        0x80070490 or 0x88890004 => "No microphone was found.",
        0x8889000A => "Another app has the microphone to itself.",
        _ => "The microphone didn’t start.",
    };

    private void Came(WasapiRecorder from, ReadOnlySpan<byte> bytes, bool silent)
    {
        if (mic != from || bytes.IsEmpty) return;
        var sound = silent ? new byte[bytes.Length] : bytes.ToArray();
        level = Math.Max(Math.Clamp((20 * Math.Log10(Math.Max(1, Quiet.Peak(sound)) / 32768.0) + 50) / 40, 0, 1), level * 0.7);
        Heard?.Invoke(sound);
    }

    private async Task Play()
    {
        if (speaker is { PlaybackState: PlaybackState.Playing }) return;
        try
        {
            speaker?.Dispose();
            speaker = await new WasapiPlayerBuilder().WithDefaultDeviceStreamRouting().WithLatency(60).BuildAsync();
            speaker.Init(new Voice(playback));
            speaker.Play();
        }
        catch (Exception e) when (e is not OutOfMemoryException) { speaker = null; }
    }

    public void Speak(byte[] sound)
    {
        playback.Add(sound);
        if (speaker is not { PlaybackState: PlaybackState.Playing }) _ = Again();
    }

    private async Task Again() { await turn.WaitAsync(); try { await Play(); } finally { turn.Release(); } }

    public void Hush() => playback.Hush();

    public async void Say(string text, string language)
    {
        try
        {
            using var makes = new SpeechSynthesizer();
            if (SpeechSynthesizer.AllVoices.FirstOrDefault(v => v.Language == language) is { } voice) makes.Voice = voice;
            using var made = await makes.SynthesizeTextToStreamAsync(text);
            using var reads = new DataReader(made);
            var all = new byte[made.Size];
            await reads.LoadAsync((uint)made.Size);
            reads.ReadBytes(all);
            if (Pcm.Wav(all) is { } wav) Speak(Pcm.At(wav.Sound, wav.Rate, Playback.Rate));
        }
        catch (Exception e) when (e is not OutOfMemoryException) { }
    }

    public async void End()
    {
        await turn.WaitAsync();
        try
        {
            var (old, loud) = (mic, speaker);
            (mic, speaker, level) = (null, null, 0);
            old?.Dispose();
            if (playback.SpeaksFor > 0) await Task.Delay(TimeSpan.FromSeconds(Math.Min(20, playback.SpeaksFor + 0.1)));
            loud?.Dispose();
        }
        finally { turn.Release(); }
    }
}
