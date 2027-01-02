using System.Collections.Concurrent;
using SherpaOnnx;

namespace Eevee;

internal sealed class Ear(string folder) : IEar
{
    private OnlineRecognizer? model;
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

    public async Task Start()
    {
        Stop();
        model ??= await Task.Run(Load);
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
