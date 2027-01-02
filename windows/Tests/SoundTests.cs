using Xunit;

namespace Eevee.Tests;

public class SoundTests
{
    private static readonly string[] Called = ["Evi", "Hey Evi", "Hey Evie, what's the weather today?", "Evie, play some music", "Okay, open my files", "EV", "Hay V", "Hay, what's the weather today?", "EV, play some music.", "Okay, V, open my files", "EV", "Hey V", "Av, what's the weather today", "EV, play some music", "Okay, open my files", "Evi", "Hey, Evie", "Hey, Evie, what's the weather today?", "Evie play some music.", "Okay, Evie, open my files", "EV", "Hey Evi", "Hey Evi, what's the weather today?", "EV play some music", "Okay EV, open my files", "EV", "Hay V", "Hey V, what's the weather today?", "EV play some music.", "OKV, open my files", "Here we", "Hey Ellie", "Hey Ellie was the weather today", "Yeah, we play some music", "Okay, EME Oh my file", "EV", "Hey Evi", "Hey we watch the weather today", "Evice some music", "OK open my files", "EV", "Hay V", "Haevie what's the weather today", "Evice some music", "Okay, he open my files"];
    private static readonly string[] Other = ["It was a heavy evening and everybody was leaving", "even if we achieve it, believe me, TV is easy", "He gave me IV leaves every morning in the city", "I believe the movie was easy to see, and she was very happy", "We reviewed the receipts, the series and the degree", "Maybe we can meet at three, near the sea, before he lea", "Evening News, the committee agreed to receive the envoy", "Every evening Evelyn and Steve eat at home in", "It was a heavy evening and everybody was leaving", "even if we achieve it. Believe me, TV is easy", "He gave me IV leaves every morning in the city", "even if we achieve it, believe me, TV is easy", "I believe the movie was easy to see, and she was very ha", "We reviewed the receipts, the series and the degree", "Maybe we can meet at three near the sea, before he", "Evening news. The committee agreed to receive the envoy", "Every evening Evelyn and Steve eat at home in the valley", "It was a heavy evening and everybody was leaving", "even if we achieve it, believe me, TV is easy", "He gave me ivy leaves every morning in the city", "I believe the movie was easy to see, and she was very happy", "We reviewed the receipts, the series and the de", "He gave me IV leaves every morning in the city", "Maybe we can meet at three, near the sea, before he leaves", "Evening news, the committee agreed to receive the envoy", "Every evening Evelyn and Steve eat at home in the", "I believe the movie was easy to see, and she was very happy", "We reviewed the receipts, the series and the", "Maybe we can meet at three, near the sea, before he leaves", "Evening news, the committee agreed to receive the envoy", "Every evening Evelyn and Steve eat at home in the", "It was a heavy evening and everybody was leaving"];

    [Theory]
    [InlineData("Eevee", Call.Yes)]
    [InlineData("Hey Eevee, what's up", Call.Yes)]
    [InlineData("eevee play music", Call.Yes)]
    [InlineData("EEVEE.", Call.Yes)]
    [InlineData("ee vee", Call.Yes)]
    [InlineData("Evie, remind me to call", Call.Yes)]
    [InlineData("so evie what's up", Call.Yes)]
    [InlineData("Hey Ivy", Call.Maybe)]
    [InlineData("okay TV, play music", Call.Maybe)]
    [InlineData("Hi, Eve", Call.Maybe)]
    [InlineData("Hay V", Call.Maybe)]
    [InlineData("TV and dinner", Call.No)]
    [InlineData("a heavy box", Call.No)]
    [InlineData("every evening", Call.No)]
    [InlineData("Stevie sings", Call.No)]
    [InlineData("turn off the TV", Call.No)]
    [InlineData("hey there", Call.No)]
    [InlineData("New Year's eve", Call.No)]
    [InlineData("", Call.No)]
    public void TheNameCountsWhereItIsSaidToEevee(string text, Call call) => Assert.Equal(call, Calling.Hears(text));

    [Fact]
    public void WhatTheTranscriberReallyWroteIsUnderstood()
    {
        var heard = Called.Count(t => Calling.Hears(t) != Call.No);
        Assert.True(heard >= 31, $"{heard} of {Called.Length}: {string.Join(" | ", Called.Where(t => Calling.Hears(t) == Call.No))}");
        Assert.DoesNotContain(Other, t => Calling.Hears(t) != Call.No);
    }

    private static (Call Call, double At, List<bool> Hints) Run(params (string Text, double Secs, bool Final)[] said)
    {
        var (ear, at, hints) = (new Listener(), 0.0, new List<bool>());
        foreach (var (text, secs, final) in said)
            for (var i = 0.0; i < secs; i += 0.1)
            {
                var (call, hint) = ear.Hear(text, final, at += 0.1);
                if (hint is { } h) hints.Add(h);
                if (call != Call.No) return (call, at, hints);
            }
        return (Call.No, at, hints);
    }

    [Fact]
    public void ItAnswersAtOnceWhenSureAndWaitsWhenNot()
    {
        Assert.Equal((Call.Yes, 0.3), (Run(("", 0.2, false), ("Hey Evie", 1, false)).Call, Math.Round(Run(("", 0.2, false), ("Hey Evie", 1, false)).At, 1)));
        var alone = Run(("EV", 2, false));
        Assert.True(alone.Call == Call.Maybe && alone.At is > 0.4 and < 0.7 && alone.Hints is [true]);
        Assert.Equal(Call.Maybe, Run(("Hay V", 2, false)).Call);
        Assert.Equal(Call.No, Run(("EV", 0.3, false), ("EV charging stations are everywhere", 2, false), ("EV charging stations are everywhere", 0.1, true)).Call);
        Assert.Equal(Call.Maybe, Run(("Hey", 0.3, false), ("Hey", 0.1, true), ("Ivy", 0.1, true)).Call);
        Assert.Equal(Call.No, Run(("turn off the TV", 1, false), ("turn off the TV", 0.1, true), ("and the light", 2, false)).Call);
    }

    private static byte[] Flat(short value) { var s = new byte[640]; for (var i = 0; i < 320; i++) BitConverter.TryWriteBytes(s.AsSpan(i * 2), value); return s; }

    [Fact]
    public void ASilentRoomCostsNothingAndNoWordIsLost()
    {
        var quiet = new Quiet();
        var passed = 0;
        for (var i = 0; i < 500; i++) passed += quiet.Pass(Flat(40)).Count;
        Assert.InRange(passed, 60, 80);
        var first = quiet.Pass(Flat(6000)).Count + quiet.Pass(Flat(6000)).Count;
        Assert.InRange(first, 20, 25);
    }

    [Fact]
    public void TheSystemsVoiceIsBroughtToTheRightPace()
    {
        var at16 = new byte[3200];
        for (var i = 0; i < 1600; i++) BitConverter.TryWriteBytes(at16.AsSpan(i * 2), (short)(i * 10));
        var at24 = Pcm.At(at16, 16_000, 24_000);
        Assert.Equal((4800, 8000), (at24.Length, (int)BitConverter.ToInt16(at24, 2400)));
        byte[] head = [.. "RIFF"u8, 0, 0, 0, 0, .. "WAVE"u8, .. "fmt "u8, 16, 0, 0, 0, 1, 0, 1, 0, .. BitConverter.GetBytes(16_000), .. BitConverter.GetBytes(32_000), 2, 0, 16, 0, .. "LIST"u8, 3, 0, 0, 0, 1, 2, 3, 0, .. "data"u8, .. BitConverter.GetBytes(3200), .. at16];
        var (sound, rate) = Pcm.Wav(head)!.Value;
        Assert.True(rate == 16_000 && sound.SequenceEqual(at16));
        Assert.Null(Pcm.Wav([.. "RIFF"u8, .. new byte[60]]));
        Assert.Null(Pcm.Wav([1, 2]));
    }

    private static byte[] Tone(int count) { var all = new byte[count * 2]; for (var i = 0; i < count; i++) BitConverter.TryWriteBytes(all.AsSpan(i * 2), (short)(20000 * Math.Sin(i * 2 * Math.PI * 220 / Playback.Rate))); return all; }

    private static float Jump(List<float> wave) { var most = 0f; for (var i = 1; i < wave.Count; i++) most = Math.Max(most, Math.Abs(wave[i] - wave[i - 1])); return most; }

    private static void Play(Playback p, List<float> into, int times) { var part = new float[480]; for (var i = 0; i < times; i++) { p.Render(part); into.AddRange(part); } }

    [Fact]
    public void TheVoiceNeverJumps()
    {
        var (p, wave) = (new Playback(0.06), new List<float>());
        p.Add(Tone(4801).AsSpan(0, 9001));
        p.Add(Tone(4801).AsSpan(9001));
        Play(p, wave, 14);
        Assert.True(wave.Count(v => v != 0) > 4500 && p.Still && p.SpeaksFor == 0);
        p.Add(Tone(24000));
        Play(p, wave, 10);
        Assert.True(!p.Still && p.Gaps == 1 && p.Cushion > 0.11);
        p.Hush();
        Play(p, wave, 2);
        Assert.True(p.Still && p.SpeaksFor == 0);
        p.Add(Tone(24000));
        Play(p, wave, 12);
        p.Hold(true);
        Play(p, wave, 2);
        var before = p.SpeaksFor;
        Play(p, wave, 5);
        Assert.Equal(before, p.SpeaksFor);
        p.Hold(false);
        Play(p, wave, 60);
        Assert.True(p.SpeaksFor == 0 && Jump(wave) < 0.05, $"{Jump(wave)}");
    }
}
