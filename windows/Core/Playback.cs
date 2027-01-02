namespace Eevee;

public sealed class Playback(double cushion, double most = 0.5)
{
    public const int Rate = 24_000;
    private const int Ease = 240;
    private readonly Lock one = new();
    private readonly Queue<float[]> chunks = new();
    private float[] now = [];
    private int at, left, tail, waited, dry, pad = (int)(cushion * Rate);
    private readonly int top = (int)(most * Rate);
    private float gain;
    private bool playing, held;
    private byte? odd;

    public int Gaps { get; private set; }
    public double Cushion { get { lock (one) return (double)pad / Rate; } }
    public bool Still { get { lock (one) return gain == 0 || !playing; } }
    public double SpeaksFor { get { lock (one) return left == 0 ? 0 : (double)(left + (playing ? 0 : Math.Max(0, pad - waited))) / Rate; } }

    public void Add(ReadOnlySpan<byte> pcm)
    {
        if (pcm.IsEmpty) return;
        lock (one)
        {
            var bytes = odd is { } before ? [before, .. pcm] : pcm.ToArray();
            odd = bytes.Length % 2 == 1 ? bytes[^1] : null;
            var count = bytes.Length / 2;
            if (count == 0) return;
            var chunk = new float[count];
            for (var i = 0; i < count; i++) chunk[i] = (short)(bytes[i * 2] | bytes[i * 2 + 1] << 8) / 32768f;
            if (left == 0 && !playing)
            {
                if (dry is > 0 and < Rate) { Gaps++; pad = Math.Min(top, pad + Rate * 6 / 100); }
                (waited, dry) = (0, 0);
            }
            chunks.Enqueue(chunk);
            left += count;
        }
    }

    public void Hush()
    {
        lock (one)
        {
            (odd, dry) = (null, 0);
            var keep = playing && !held ? Math.Min(left, Ease) : 0;
            var end = new float[keep];
            for (var i = 0; i < keep; i++) end[i] = Next();
            chunks.Clear();
            (now, at, left, tail) = (end, 0, keep, keep);
            if (left == 0) (playing, gain) = (false, 0);
        }
    }

    public void Hold(bool on) { lock (one) held = on; }

    private float Next()
    {
        while (at >= now.Length) { now = chunks.Dequeue(); at = 0; }
        return now[at++];
    }

    public void Render(Span<float> to)
    {
        const float step = 1f / Ease;
        lock (one)
        {
            if (!playing && left > 0 && !held) { if (left >= pad || waited >= pad) playing = true; else waited += to.Length; }
            if (!playing && left == 0 && dry > 0) dry += to.Length;
            for (var i = 0; i < to.Length; i++)
            {
                if (!playing || left == 0 || held && gain == 0) { to[i] = 0; continue; }
                gain = held ? Math.Max(0, gain - step) : Math.Min(Math.Min(gain + step, 1), ((tail > 0 ? tail : left) - 1) * step);
                to[i] = Next() * gain;
                left--;
                if (tail > 0) { if (--tail == 0) (playing, gain, waited) = (false, 0, 0); }
                else if (left == 0) (playing, gain, waited, dry) = (false, 0, 0, 1);
            }
        }
    }
}
