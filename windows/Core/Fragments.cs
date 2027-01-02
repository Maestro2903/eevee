using System.Buffers.Binary;
using System.Text;

namespace Eevee;

public sealed record Tier(string Id, int Side, int Rate, double Fps)
{
    public static readonly Tier[] Films = [new("v0", 240, 130_000, 30), new("v1", 360, 350_000, 30), new("v2", 480, 800_000, 30), new("v3", 720, 1_800_000, 30), new("v4", 1080, 4_000_000, 30), new("v5", 1080, 8_000_000, 60)];
    public static readonly Tier[] Sounds = [new("a0", 2, 96_000, 48_000), new("a1", 2, 128_000, 48_000), new("a2", 2, 192_000, 48_000)];
    public static Tier? Named(string id) => Films.Concat(Sounds).FirstOrDefault(t => t.Id == id);
    public bool IsSound => Id[0] == 'a';

    public (int Wide, int High) Fits(double wide, double high)
    {
        var scale = Math.Min(1, Side / Math.Max(1, Math.Min(wide, high)));
        int Even(double x) => Math.Max(2, (int)Math.Floor(x * scale / 2 + 0.01) * 2);
        return (Even(wide), Even(high));
    }

    public static IReadOnlyList<Tier> Offered(double wide, double high, double rate, double fps)
    {
        var small = (int)Math.Min(wide, high);
        List<Tier> all = [];
        foreach (var t in Films)
        {
            if (all.Count > 0 && (all[^1].Side >= small && t.Side > all[^1].Side || all[^1].Rate > Math.Max(rate, 1) * 1.2)) break;
            if (t.Id == "v5" && fps < 50 && rate < 12_000_000) continue;
            all.Add(t);
        }
        return all;
    }

    public static double Pace(double nominal, double most)
    {
        var fps = nominal > 1 ? nominal : 30;
        if (Math.Abs(fps - Math.Round(fps)) < 0.1) fps = Math.Round(fps);
        while (fps > most + 1) fps /= 2;
        return Math.Max(1, fps);
    }
}

public sealed record Reel(bool Sound, int Scale, int Wide, int High, int Turn, byte[] Sps, byte[] Pps, byte[] Kind, int Rate)
{
    public const int Seconds10 = 32;

    private static byte[] Box(string name, params byte[][] inside)
    {
        var all = new byte[8 + inside.Sum(i => i.Length)];
        BinaryPrimitives.WriteUInt32BigEndian(all, (uint)all.Length);
        Encoding.ASCII.GetBytes(name, all.AsSpan(4));
        var at = 8;
        foreach (var i in inside) { i.CopyTo(all, at); at += i.Length; }
        return all;
    }

    private static byte[] Full(string name, int version, int flags, params byte[][] inside) => Box(name, [[(byte)version, (byte)(flags >> 16), (byte)(flags >> 8), (byte)flags], .. inside]);
    private static byte[] N4(params long[] all) { var b = new byte[all.Length * 4]; for (var i = 0; i < all.Length; i++) BinaryPrimitives.WriteUInt32BigEndian(b.AsSpan(i * 4), (uint)all[i]); return b; }
    private static byte[] N2(params int[] all) { var b = new byte[all.Length * 2]; for (var i = 0; i < all.Length; i++) BinaryPrimitives.WriteUInt16BigEndian(b.AsSpan(i * 2), (ushort)all[i]); return b; }
    private static byte[] N8(long one) { var b = new byte[8]; BinaryPrimitives.WriteInt64BigEndian(b, one); return b; }

    private byte[] Matrix()
    {
        const int One = 0x10000;
        return Turn switch { 90 => N4(0, One, 0, -One, 0, 0, (long)High << 16, 0, 0x40000000), 180 => N4(-One, 0, 0, 0, -One, 0, (long)Wide << 16, (long)High << 16, 0x40000000), 270 => N4(0, -One, 0, One, 0, 0, 0, (long)Wide << 16, 0x40000000), _ => N4(One, 0, 0, 0, One, 0, 0, 0, 0x40000000) };
    }

    private byte[] Entry()
    {
        if (Sound)
        {
            var about = new byte[] { 0x04, (byte)(13 + 2 + Kind.Length), 0x40, 0x15, 0, 0, 0 };
            byte[] esds = [0x03, (byte)(3 + about.Length + 8 + 2 + Kind.Length + 3), 0, 1, 0, .. about, .. N4(Rate, Rate), 0x05, (byte)Kind.Length, .. Kind, 0x06, 1, 2];
            return Box("mp4a", new byte[6], N2(1), new byte[8], N2(2, 16, 0, 0), N4((long)Scale << 16), Full("esds", 0, 0, esds));
        }
        byte[] shape = [1, Sps[1], Sps[2], Sps[3], 0xFF, 0xE1, .. N2(Sps.Length), .. Sps, 1, .. N2(Pps.Length), .. Pps];
        return Box("avc1", new byte[6], N2(1), new byte[16], N2(Wide, High), N4(0x480000, 0x480000, 0), N2(1), new byte[32], N2(0x18, 0xFFFF), Box("avcC", shape), Box("colr", Encoding.ASCII.GetBytes("nclx"), N2(1, 1, 1), [0]), Box("pasp", N4(1, 1)));
    }

    public byte[] Start()
    {
        var plain = new Reel(false, 1, 0, 0, 0, [], [], [], 0);
        var head = Full("mvhd", 0, 0, N4(0, 0, 1000, 0, 0x10000), N2(0x100, 0), N4(0, 0), plain.Matrix(), new byte[24], N4(2));
        var track = Full("tkhd", 0, 7, N4(0, 0, 1, 0, 0), new byte[8], N2(0, 0, Sound ? 0x100 : 0, 0), Matrix(), N4((long)Wide << 16, (long)High << 16));
        var table = Box("stbl", Full("stsd", 0, 0, N4(1), Entry()), Full("stts", 0, 0, N4(0)), Full("stsc", 0, 0, N4(0)), Full("stsz", 0, 0, N4(0, 0)), Full("stco", 0, 0, N4(0)));
        var media = Box("mdia", Full("mdhd", 0, 0, N4(0, 0, Scale, 0), N2(0x55C4, 0)), Full("hdlr", 0, 0, N4(0), Encoding.ASCII.GetBytes(Sound ? "soun" : "vide"), new byte[12], Encoding.ASCII.GetBytes("Eevee\0")),
            Box("minf", Sound ? Full("smhd", 0, 0, new byte[4]) : Full("vmhd", 0, 1, new byte[8]), Box("dinf", Full("dref", 0, 0, N4(1), Full("url ", 0, 1))), table));
        return [.. Box("ftyp", Encoding.ASCII.GetBytes("iso6"), N4(1), Encoding.ASCII.GetBytes("iso6mp41")), .. Box("moov", head, Box("trak", track, media), Box("mvex", Full("trex", 0, 0, N4(1, 1, 0, 0, 0))))];
    }

    public static byte[] Piece(int number, long begins, IReadOnlyList<(byte[] Data, int Long, bool Key)> all)
    {
        var rows = new byte[all.Count][];
        for (var i = 0; i < all.Count; i++) rows[i] = N4(all[i].Long, all[i].Data.Length, all[i].Key ? 0x02000000 : 0x01010000);
        byte[] Made(int offset) => Box("moof", Full("mfhd", 0, 0, N4(number)), Box("traf", Full("tfhd", 0, 0x020000, N4(1)), Full("tfdt", 1, 0, N8(begins)), Full("trun", 0, 0x701, [N4(all.Count, offset), .. rows])));
        var size = Made(0).Length;
        return [.. Box("styp", Encoding.ASCII.GetBytes("msdh"), N4(0), Encoding.ASCII.GetBytes("msdhmsix")), .. Made(size + 8), .. Box("mdat", [.. all.Select(a => a.Data)])];
    }

    public static IEnumerable<Range> Units(byte[] flow)
    {
        int Next(int from) { for (var i = from; i + 2 < flow.Length; i++) if (flow[i] == 0 && flow[i + 1] == 0 && flow[i + 2] == 1) return i; return -1; }
        for (var at = Next(0); at >= 0;)
        {
            var begins = at + 3;
            var next = Next(begins);
            var ends = next < 0 ? flow.Length : next;
            while (ends > begins && flow[ends - 1] == 0) ends--;
            if (ends > begins) yield return begins..ends;
            at = next;
        }
    }

    public static (byte[] Data, byte[]? Sps, byte[]? Pps, bool Key) Framed(byte[] flow)
    {
        using var to = new MemoryStream(flow.Length + 16);
        byte[]? sps = null, pps = null;
        var key = false;
        foreach (var r in Units(flow))
        {
            var unit = flow[r];
            switch (unit[0] & 31)
            {
                case 7: sps = unit; continue;
                case 8: pps = unit; continue;
                case 9: continue;
                case 5: key = true; break;
            }
            to.Write(N4(unit.Length));
            to.Write(unit);
        }
        return (to.ToArray(), sps, pps, key);
    }
}
