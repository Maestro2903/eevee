using System.Runtime.InteropServices;

namespace Eevee;

internal sealed class Gone(int code) : Exception("0x" + code.ToString("X8")) { public int Code => code; }

internal sealed unsafe class Mf : IDisposable
{
    public static readonly Guid Major = new("48eba18e-f8c9-4687-bf11-0a74c9f96a8f"), Sub = new("f7e34c9a-42e8-4714-b74b-cb29d72c35e5"), Size = new("1652c33d-d6b2-4012-b834-72030849a37d"), Rate = new("c459a2e8-3d2c-4e44-b132-fee5156c7bb0"),
        Aspect = new("c6376a1e-8d0a-4027-be45-6d9a0ad39bb6"), Lines = new("e2724bb8-e676-4806-b4b2-a8d6efb44ccd"), Bits = new("20332624-fb0d-4d9e-bd0d-cbf6786c102e"), Profile = new("ad76a80b-2d5c-4e0b-b375-64e520137036"),
        Turned = new("c380465d-2271-428c-9b83-ecea3b4a85c1"), Channels = new("37e48bf5-645e-4c5b-89de-ada9e29b696a"), Hertz = new("5faeeae7-0290-4c31-9e8a-c534f68d9dba"), PerSecond = new("1aab75c8-cfef-451c-ab95-ac034b8e1731"),
        Align = new("322de230-9eeb-43bd-ab7a-ff412251541d"), Depth = new("f2deb57f-40fa-4764-aa33-ed4f2d1ff669"), Long = new("6c990d33-bb8e-477a-8598-0d5d96fcd88a"), Shapes = new("0f81da2c-b537-4672-a8b2-a681b17307a3"),
        Chips = new("a634a91c-822b-41b9-a494-4de4643612b0"), Clean = new("9cdf01d8-a0f0-43ba-b077-eaa06cbd728a"), Header = new("3c036de7-3ad0-4c9e-9216-ee6d6ac21cb3"), Blob = new("b6bc765f-4c3b-40a4-bd51-2535b66fe09d");
    public static readonly Guid Video = Made(0x73646976), Audio = Made(0x73647561), Nv12 = Made(0x3231564E), H264 = Made(0x34363248), Float = Made(3), Pcm = Made(1), Aac = Made(0x1610);
    private static Guid Made(uint first) => new(first, 0, 0x10, 0x80, 0, 0, 0xAA, 0, 0x38, 0x9B, 0x71);

    [DllImport("mfplat.dll")] private static extern int MFStartup(uint version, uint how);
    [DllImport("mfplat.dll")] private static extern int MFCreateAttributes(out nint made, uint count);
    [DllImport("mfplat.dll")] private static extern int MFCreateMediaType(out nint made);
    [DllImport("mfplat.dll")] private static extern int MFCreateSample(out nint made);
    [DllImport("mfplat.dll")] private static extern int MFCreateMemoryBuffer(uint most, out nint made);
    [DllImport("mfreadwrite.dll", CharSet = CharSet.Unicode)] private static extern int MFCreateSourceReaderFromURL(string at, nint how, out nint made);
    [DllImport("ole32.dll")] private static extern int CoCreateInstance(in Guid what, nint outer, uint where, in Guid as_, out nint made);

    public nint At { get; private set; }
    public Mf(nint at) => At = at;
    public void Dispose() { if (At != 0) Marshal.Release(At); At = 0; }

    private static readonly Lazy<int> Ready = new(() => MFStartup(0x20070, 0));
    public static void Begin() => Is(Ready.Value);
    public static int Is(int code) => code < 0 ? throw new Gone(code) : code;
    private void** Table => *(void***)At;

    public static Mf Kind(Guid major, Guid sub) { Is(MFCreateMediaType(out var p)); return new Mf(p).Put(Major, major).Put(Sub, sub); }
    public static Mf Notes(int count) { Is(MFCreateAttributes(out var p, (uint)count)); return new Mf(p); }
    public static Mf? Reader(string path, Mf how) { Is(MFCreateSourceReaderFromURL(path, how.At, out var p)); return new Mf(p); }
    public static Mf Worker(string id) { Is(CoCreateInstance(new Guid(id), 0, 1, new Guid("bf94c121-5b05-4e6f-8000-ba598961414d"), out var p)); return new Mf(p); }

    public static Mf Sample(ReadOnlySpan<byte> data, long time, long dur)
    {
        Is(MFCreateMemoryBuffer((uint)data.Length, out var b));
        using var held = new Mf(b);
        data.CopyTo(held.Open(out _, data.Length));
        held.Shut();
        Is(((delegate* unmanaged<nint, uint, int>)held.Table[6])(held.At, (uint)data.Length));
        return Sample(held, time, dur);
    }

    public static Mf Room(int most) { Is(MFCreateMemoryBuffer((uint)most, out var b)); using var held = new Mf(b); return Sample(held, 0, 0); }

    public static Mf Sample(Mf buffer, long time, long dur)
    {
        Is(MFCreateSample(out var p));
        var s = new Mf(p);
        Is(((delegate* unmanaged<nint, nint, int>)s.Table[42])(s.At, buffer.At));
        Is(((delegate* unmanaged<nint, long, int>)s.Table[36])(s.At, time));
        Is(((delegate* unmanaged<nint, long, int>)s.Table[38])(s.At, dur));
        return s;
    }

    private Span<byte> Open(out int now, int whole = -1)
    {
        byte* p; uint most, used;
        Is(((delegate* unmanaged<nint, byte**, uint*, uint*, int>)Table[3])(At, &p, &most, &used));
        now = (int)used;
        return new Span<byte>(p, whole < 0 ? now : whole);
    }

    private void Shut() => ((delegate* unmanaged<nint, int>)Table[4])(At);

    public Mf Whole() { nint p; Is(((delegate* unmanaged<nint, nint*, int>)Table[41])(At, &p)); return new Mf(p); }
    public byte[] Bytes() { using var b = Whole(); var all = b.Open(out _).ToArray(); b.Shut(); return all; }
    public long Time { get { long t; return ((delegate* unmanaged<nint, long*, int>)Table[35])(At, &t) < 0 ? 0 : t; } }

    public Mf Put(Guid what, Guid one) { Is(((delegate* unmanaged<nint, Guid*, Guid*, int>)Table[24])(At, &what, &one)); return this; }
    public Mf Put(Guid what, int one) { Is(((delegate* unmanaged<nint, Guid*, uint, int>)Table[21])(At, &what, (uint)one)); return this; }
    public Mf Put(Guid what, int high, int low) { Is(((delegate* unmanaged<nint, Guid*, ulong, int>)Table[22])(At, &what, (ulong)(uint)high << 32 | (uint)low)); return this; }
    public int? Int(Guid what) { uint n; return ((delegate* unmanaged<nint, Guid*, uint*, int>)Table[7])(At, &what, &n) < 0 ? null : (int)n; }
    public (int High, int Low)? Two(Guid what) { ulong n; return ((delegate* unmanaged<nint, Guid*, ulong*, int>)Table[8])(At, &what, &n) < 0 ? null : ((int)(n >> 32), (int)(uint)n); }

    public byte[] Data(Guid what)
    {
        uint n;
        if (((delegate* unmanaged<nint, Guid*, uint*, int>)Table[14])(At, &what, &n) < 0) return [];
        var all = new byte[n];
        fixed (byte* p = all) return ((delegate* unmanaged<nint, Guid*, byte*, uint, uint*, int>)Table[15])(At, &what, p, n, &n) < 0 ? [] : all;
    }

    public void Choose(uint stream, bool on) => Is(((delegate* unmanaged<nint, uint, int, int>)Table[4])(At, stream, on ? 1 : 0));
    public Mf? Native(uint stream) { nint p; return ((delegate* unmanaged<nint, uint, uint, nint*, int>)Table[5])(At, stream, 0, &p) < 0 ? null : new Mf(p); }
    public Mf Now(uint stream) { nint p; Is(((delegate* unmanaged<nint, uint, nint*, int>)Table[6])(At, stream, &p)); return new Mf(p); }
    public void Want(uint stream, Mf kind) => Is(((delegate* unmanaged<nint, uint, uint*, nint, int>)Table[7])(At, stream, null, kind.At));

    public void Seek(long to)
    {
        var none = Guid.Empty;
        var v = stackalloc long[3];
        (v[0], v[1], v[2]) = (20, to, 0);
        Is(((delegate* unmanaged<nint, Guid*, long*, int>)Table[8])(At, &none, v));
    }

    public double Seconds()
    {
        var what = Long;
        var v = stackalloc long[3];
        (v[0], v[1], v[2]) = (0, 0, 0);
        return ((delegate* unmanaged<nint, uint, Guid*, long*, int>)Table[12])(At, 0xFFFFFFFF, &what, v) < 0 ? 0 : v[1] / 1e7;
    }

    public (Mf? One, long Time, bool Over) Read(uint stream)
    {
        uint which, flags; long time; nint p;
        Is(((delegate* unmanaged<nint, uint, uint, uint*, uint*, long*, nint*, int>)Table[9])(At, stream, 0, &which, &flags, &time, &p));
        if ((flags & 1) != 0) { if (p != 0) Marshal.Release(p); throw new Gone(unchecked((int)0x80004005)); }
        return (p == 0 ? null : new Mf(p), time, (flags & 2) != 0);
    }

    public void Takes(Mf kind) => Is(((delegate* unmanaged<nint, uint, nint, uint, int>)Table[15])(At, 0, kind.At, 0));
    public void Gives(Mf kind) => Is(((delegate* unmanaged<nint, uint, nint, uint, int>)Table[16])(At, 0, kind.At, 0));
    public Mf Giving() { nint p; Is(((delegate* unmanaged<nint, uint, nint*, int>)Table[18])(At, 0, &p)); return new Mf(p); }
    public Mf? Could(uint which) { nint p; return ((delegate* unmanaged<nint, uint, uint, nint*, int>)Table[14])(At, 0, which, &p) < 0 ? null : new Mf(p); }
    public void Tell(uint what) => Is(((delegate* unmanaged<nint, uint, nuint, int>)Table[23])(At, what, 0));
    public int Give(Mf sample) => ((delegate* unmanaged<nint, uint, nint, uint, int>)Table[24])(At, 0, sample.At, 0);
    public (bool Own, int Most) Needs() { var v = stackalloc uint[3]; Is(((delegate* unmanaged<nint, uint, uint*, int>)Table[7])(At, 0, v)); return ((v[0] & 0x100) != 0, (int)v[1]); }

    [StructLayout(LayoutKind.Sequential)] private struct Out { public uint Id; public nint Sample; public uint State; public nint Events; }

    public Mf? Take(bool own, int most)
    {
        for (var tries = 0; tries < 4; tries++)
        {
            var mine = own ? null : Room(Math.Max(most, 1 << 16));
            var o = new Out { Sample = mine?.At ?? 0 };
            uint state;
            var code = ((delegate* unmanaged<nint, uint, uint, Out*, uint*, int>)Table[25])(At, 0, 1, &o, &state);
            if (o.Events != 0) Marshal.Release(o.Events);
            if (code >= 0) return mine ?? new Mf(o.Sample);
            mine?.Dispose();
            if (code == unchecked((int)0xC00D6D72)) return null;
            if (code != unchecked((int)0xC00D6D61)) throw new Gone(code);
            using var next = Could(0) ?? throw new Gone(code);
            Gives(next);
        }
        return null;
    }

    public void Set(string what, int value, bool yes = false)
    {
        var id = new Guid("901db4c7-31ce-41a2-85dc-8fa0bf41b8da");
        if (Marshal.QueryInterface(At, in id, out var p) < 0) return;
        using var codec = new Mf(p);
        var key = new Guid(what);
        var v = stackalloc long[3];
        (v[0], v[1], v[2]) = (yes ? 11 : 19, yes ? (value != 0 ? 0xFFFF : 0) : value, 0);
        ((delegate* unmanaged<nint, Guid*, long*, int>)codec.Table[9])(codec.At, &key, v);
    }
}
