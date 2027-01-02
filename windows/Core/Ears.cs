namespace Eevee;

public sealed class Quiet
{
    private double level = 200, lasted, still;
    private readonly Queue<byte[]> held = new();
    private double kept;

    public static double Lasts(byte[] sound) => sound.Length / 32_000.0;

    public static int Peak(byte[] sound)
    {
        var top = 0;
        for (var i = 0; i + 1 < sound.Length; i += 2) top = Math.Max(top, Math.Abs((int)(short)(sound[i] | sound[i + 1] << 8)));
        return top;
    }

    private bool Heard(int peak, double secs)
    {
        level += (peak - level) * Math.Min(1, secs * (peak < level ? 6 : 0.12));
        lasted = peak > Math.Min(1400, Math.Max(260, level * 2)) ? lasted + secs : 0;
        return lasted >= 0.03;
    }

    public IReadOnlyList<byte[]> Pass(byte[] sound)
    {
        var secs = Lasts(sound);
        still = Heard(Peak(sound), secs) ? 0 : still + secs;
        if (still >= 1.5)
        {
            held.Enqueue(sound);
            kept += secs;
            while (kept > 0.45 && held.Count > 1) kept -= Lasts(held.Dequeue());
            return [];
        }
        byte[][] all = [.. held, sound];
        held.Clear();
        kept = 0;
        return all;
    }
}

public sealed class Listener
{
    private string last = "", settled = "";
    private double changed;
    private bool hinted, over;

    public (Call Call, bool? Hint) Hear(string text, bool final, double at)
    {
        if (over) return (Call.No, null);
        if (text != last) (last, changed) = (text, at);
        var (alone, call) = (Calling.Single(text), Calling.Hears(text));
        if (call == Call.No && settled.Length > 0 && text.Length > 0 && Calling.Hears(settled + " " + text) != Call.No) call = Call.Maybe;
        if (final) (settled, last) = (text, "");
        if (call == Call.Yes && !alone || call == Call.Maybe && (final || at - changed >= (alone ? 0.4 : 0.7))) { over = true; return (call, null); }
        var hint = !final && (call != Call.No || Calling.Hints(text));
        if (hint == hinted) return (Call.No, null);
        hinted = hint;
        return (Call.No, hint);
    }
}

public static class Pcm
{
    public static byte[] At(byte[] pcm, int from, int to)
    {
        if (from == to || pcm.Length < 4) return pcm;
        short Of(int i) => (short)(pcm[i * 2] | pcm[i * 2 + 1] << 8);
        var (had, makes) = (pcm.Length / 2, (int)((long)(pcm.Length / 2) * to / from));
        var made = new byte[makes * 2];
        for (var i = 0; i < makes; i++)
        {
            var at = (double)i * from / to;
            var low = Math.Min((int)at, had - 1);
            var v = (short)(Of(low) + (Of(Math.Min(low + 1, had - 1)) - Of(low)) * (at - low));
            (made[i * 2], made[i * 2 + 1]) = ((byte)v, (byte)(v >> 8));
        }
        return made;
    }

    public static (byte[] Sound, int Rate)? Wav(byte[] file)
    {
        if (file.Length < 44 || file[0] != 'R' || file[8] != 'W') return null;
        var (at, rate) = (12, 0);
        while (at + 8 <= file.Length)
        {
            var (name, size) = (System.Text.Encoding.ASCII.GetString(file, at, 4), BitConverter.ToInt32(file, at + 4));
            if (size < 0) return null;
            if (name == "fmt " && size >= 16 && at + 24 <= file.Length)
            {
                if (BitConverter.ToInt16(file, at + 10) != 1 || BitConverter.ToInt16(file, at + 22) != 16) return null;
                rate = BitConverter.ToInt32(file, at + 12);
            }
            if (name == "data") return rate > 0 ? (file[(at + 8)..(int)Math.Min(file.Length, (long)at + 8 + size)], rate) : null;
            at += 8 + size + size % 2;
        }
        return null;
    }
}
