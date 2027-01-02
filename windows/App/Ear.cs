using System.Collections.Concurrent;
using SherpaOnnx;

namespace Eevee;

internal sealed class Ear(string folder) : IEar
{
    private Task<OnlineRecognizer>? loading;
    private BlockingCollection<byte[]>? going;

    public event Action<Call>? Called;
    public event Action<bool>? Hinted;
    public event Action? Failed;
    public bool Here => File.Exists(Path.Combine(folder, "encoder.onnx"));

    private OnlineRecognizer Load()
    {
        var c = new OnlineRecognizerConfig();
        c.FeatConfig.SampleRate = 16_000;
        c.FeatConfig.FeatureDim = 80;
        (c.ModelConfig.Transducer.Encoder, c.ModelConfig.Transducer.Decoder, c.ModelConfig.Transducer.Joiner) = (Path.Combine(folder, "encoder.onnx"), Path.Combine(folder, "decoder.onnx"), Path.Combine(folder, "joiner.onnx"));
        c.ModelConfig.Tokens = Path.Combine(folder, "tokens.txt");
        c.ModelConfig.NumThreads = 1;
        c.ModelConfig.Provider = "cpu";
        c.DecodingMethod = "greedy_search";
        c.EnableEndpoint = 1;
        (c.Rule1MinTrailingSilence, c.Rule2MinTrailingSilence, c.Rule3MinUtteranceLength) = (1.2f, 0.7f, 12);
        return new OnlineRecognizer(c);
    }

    public async Task<OnlineRecognizer> Model()
    {
        var mine = loading ??= Task.Run(Load);
        try { return await mine; } catch { if (loading == mine) loading = null; throw; }
    }

    public async Task Start()
    {
        Stop();
        var model = await Model();
        var mine = new BlockingCollection<byte[]>(600);
        going = mine;
        new Thread(() => Run(model, mine)) { IsBackground = true, Priority = ThreadPriority.BelowNormal, Name = "Eevee's ear" }.Start();
    }

    private void Run(OnlineRecognizer model, BlockingCollection<byte[]> from)
    {
        try
        {
            using var stream = model.CreateStream();
            var (ear, quiet, at) = (new Listener(), new Quiet(), 0.0);
            foreach (var sound in from.GetConsumingEnumerable())
                foreach (var piece in quiet.Pass(sound))
                {
                    var samples = new float[piece.Length / 2];
                    for (var i = 0; i < samples.Length; i++) samples[i] = (short)(piece[i * 2] | piece[i * 2 + 1] << 8) / 32768f;
                    stream.AcceptWaveform(16_000, samples);
                    at += Quiet.Lasts(piece);
                    while (model.IsReady(stream)) model.Decode(stream);
                    var (text, final) = (model.GetResult(stream).Text, model.IsEndpoint(stream));
                    var (call, hint) = ear.Hear(text, final, at);
                    if (final) model.Reset(stream);
                    if (going != from) return;
                    if (hint is { } on) Hinted?.Invoke(on);
                    if (call == Call.No) continue;
                    Called?.Invoke(call);
                    return;
                }
        }
        catch (Exception e) when (e is InvalidOperationException or System.Runtime.InteropServices.SEHException or ObjectDisposedException) { if (going == from) Failed?.Invoke(); }
    }

    public void Hear(byte[] sound) { try { going?.TryAdd(sound); } catch (InvalidOperationException) { } }
    public void Stop() { var old = going; going = null; old?.CompleteAdding(); }
}

internal sealed class Scribe
{
    private readonly BlockingCollection<byte[]> from = [];
    private readonly TaskCompletionSource<string> done = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private volatile bool dropped;

    public event Action<string>? Words;
    public Task<string> Said => done.Task;

    public void Begin(OnlineRecognizer model) => new Thread(() => Run(model)) { IsBackground = true, Name = "Eevee's dictation" }.Start();
    public void Hear(byte[] sound) { try { from.Add(sound); } catch (InvalidOperationException) { } }
    public void Finish() => from.CompleteAdding();
    public void Drop() { dropped = true; from.CompleteAdding(); }

    private void Run(OnlineRecognizer model)
    {
        try
        {
            using var stream = model.CreateStream();
            var (before, now, last, at, changed) = (new System.Text.StringBuilder(), "", "", 0.0, 0.0);
            void Take(float[] samples)
            {
                stream.AcceptWaveform(16_000, samples);
                at += samples.Length / 16_000.0;
                while (!dropped && model.IsReady(stream)) model.Decode(stream);
                now = model.GetResult(stream).Text.Trim();
                if (now != last) { (last, changed) = (now, at); Words?.Invoke($"{before} {now}".Trim()); }
            }
            foreach (var sound in from.GetConsumingEnumerable())
            {
                if (dropped) break;
                var samples = new float[sound.Length / 2];
                for (var i = 0; i < samples.Length; i++) samples[i] = (short)(sound[i * 2] | sound[i * 2 + 1] << 8) / 32768f;
                Take(samples);
                if (now.Length == 0 || at - changed < 0.9 || !model.IsEndpoint(stream)) continue;
                before.Append(before.Length > 0 ? " " : "").Append(now);
                model.Reset(stream);
                (now, last) = ("", "");
            }
            if (!dropped)
            {
                Take(new float[12_800]);
                stream.InputFinished();
                while (model.IsReady(stream)) model.Decode(stream);
                now = model.GetResult(stream).Text.Trim();
            }
            done.TrySetResult(dropped ? "" : $"{before} {now}".Trim());
        }
        catch (Exception e) when (e is InvalidOperationException or System.Runtime.InteropServices.SEHException or ObjectDisposedException) { done.TrySetException(new IOException("Listening stopped.", e)); }
    }
}
