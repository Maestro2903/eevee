using System.Buffers.Binary;
using System.IO;
using System.Text;
using System.Text.Json.Nodes;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;

namespace Eevee;

internal sealed class Trouble(string text) : Exception(text);

internal sealed class Cutter
{
    public const double Length = 3.2;
    private const int Ahead = 3, Hz = 48_000, Frame = 1024, PerPiece = 150;
    private const uint Film = 0xFFFFFFFC, Sound = 0xFFFFFFFD, Every = 0xFFFFFFFE;

    public string Path { get; }
    public DateTime Of { get; }
    public Tier Tier { get; }
    private readonly int first, begins;
    private readonly Action<int, byte[]> keep;
    private readonly Dictionary<int, byte[]> pieces = [];
    private readonly List<(int N, TaskCompletionSource<byte[]> Tell)> waiting = [];
    private byte[]? start;
    private int made, wanted;
    private bool over, stopped;
    private string? trouble;
    private DateTime moved = DateTime.UtcNow;

    public Cutter(string path, DateTime of, Tier tier, int from, Action<int, byte[]> keep)
    {
        (Path, Of, Tier, first, this.keep) = (path, of, tier, from, keep);
        begins = tier.IsSound ? Math.Max(0, from - 1) : from;
        (made, wanted) = (from - 1, from);
        var t = new Thread(() =>
        {
            try { Mf.Begin(); if (tier.IsSound) Hear(); else See(); End(null); }
            catch (Trouble e) { End(e.Message); }
            catch (Exception e) when (e is not OutOfMemoryException) { End(e is Gone { Code: unchecked((int)0xC00D5212) or unchecked((int)0xC00D36B4) } ? "This PC has no codec for that film." : "That film couldn’t be read."); }
        }) { IsBackground = true, Priority = ThreadPriority.BelowNormal };
        t.Start();
    }

    public DateTime Used { get; private set; } = DateTime.UtcNow;
    private bool Stuck => waiting.Count > 0 && DateTime.UtcNow - moved > TimeSpan.FromSeconds(8);
    public bool Covers(int n) { lock (pieces) return !stopped && !(Stuck && !over) && trouble is null && (n < 0 ? start is not null || !over : n >= first && n <= made + Ahead + 2 && (n > made ? !over : pieces.ContainsKey(n))); }

    public Task<byte[]>? Ask(int n)
    {
        lock (pieces)
        {
            Used = DateTime.UtcNow;
            if (n >= 0) { wanted = Math.Max(wanted, n); Monitor.PulseAll(pieces); }
            if ((n < 0 ? start : pieces.GetValueOrDefault(n)) is { } known) return Task.FromResult(known);
            if (stopped) return null;
            if (over) return Task.FromException<byte[]>(new Trouble(trouble ?? "That part isn’t there."));
            if (waiting.Count == 0) moved = DateTime.UtcNow;
            var tell = new TaskCompletionSource<byte[]>(TaskCreationOptions.RunContinuationsAsynchronously);
            waiting.Add((n, tell));
            return tell.Task;
        }
    }

    public void Stop() => End("Stopped.", true);

    private void End(string? text, bool stop = false)
    {
        lock (pieces)
        {
            if (over) return;
            (over, stopped, trouble) = (true, stop, text);
            foreach (var (_, tell) in waiting) if (stop) tell.TrySetCanceled(); else tell.TrySetException(new Trouble(text ?? "That part isn’t there."));
            waiting.Clear();
            Monitor.PulseAll(pieces);
        }
    }

    private void Put(int n, byte[] data)
    {
        lock (pieces)
        {
            moved = DateTime.UtcNow;
            if (n < 0) start = data;
            else
            {
                if (n < first) return;
                pieces[n] = data;
                foreach (var old in pieces.Keys.Where(k => k <= n - 12).ToList()) pieces.Remove(old);
                made = Math.Max(made, n);
            }
            foreach (var w in waiting.Where(w => w.N == n).ToList()) { w.Tell.TrySetResult(data); waiting.Remove(w); }
        }
        if (n >= 0) keep(n, data);
    }

    private bool MayGoOn(int n)
    {
        lock (pieces)
        {
            while (!over && n > wanted + Ahead) Monitor.Wait(pieces, 1000);
            return !over;
        }
    }

    private static Mf Opened(string path, uint stream)
    {
        using var how = Mf.Notes(2).Put(Mf.Shapes, 1).Put(Mf.Chips, 1);
        var reader = Mf.Reader(path, how)!;
        reader.Choose(Every, false);
        reader.Choose(stream, true);
        return reader;
    }

    public static (double Wide, double High, int Turn, double Fps, double Rate)? Seen(Mf reader)
    {
        using var kind = reader.Native(Film);
        if (kind?.Two(Mf.Size) is not { } size) return null;
        var shape = kind.Two(Mf.Aspect) is { High: > 0, Low: > 0 } a ? (double)a.High / a.Low : 1;
        var fps = kind.Two(Mf.Rate) is { High: > 0, Low: > 0 } r ? (double)r.High / r.Low : 30;
        return (size.High * shape, size.Low, kind.Int(Mf.Turned) ?? 0, fps, kind.Int(Mf.Bits) ?? 0);
    }

    private void See()
    {
        using var reader = Opened(Path, Film);
        var (wide, high, turn, nominal, _) = Seen(reader) ?? throw new Trouble("There’s no picture.");
        var (w, h) = turn is 90 or 270 ? Tier.Fits(high, wide) : Tier.Fits(wide, high);
        var fps = Tier.Pace(nominal, Tier.Fps);
        var scale = (int)Math.Round(fps * 1000);
        double At(long i) => i * 1000.0 / scale;
        using (var want = Mf.Kind(Mf.Video, Mf.Nv12).Put(Mf.Size, w, h).Put(Mf.Aspect, 1, 1).Put(Mf.Lines, 2)) reader.Want(Film, want);
        using var codes = Mf.Worker("6ca50344-051a-4ded-9779-a43305165e35");
        codes.Set("9c27891a-ed7a-40e1-88e8-b22727a024ee", 1, true);
        codes.Set("1c0608e9-370c-4710-8a58-cb6181c42423", 1);
        codes.Set("9651eae4-39b9-4ebf-85ef-d7f444ec7465", Tier.Rate * 3 / 2);
        codes.Set("95f31b26-95a4-41aa-9303-246a7fc6eef1", (int)Math.Ceiling(fps * Length) + 2);
        codes.Set("8d390aac-dc5c-4200-b57f-814d04babab2", 0);
        using (var to = Mf.Kind(Mf.Video, Mf.H264).Put(Mf.Bits, Tier.Rate).Put(Mf.Size, w, h).Put(Mf.Rate, scale, 1000).Put(Mf.Aspect, 1, 1).Put(Mf.Lines, 2).Put(Mf.Profile, 100)) codes.Gives(to);
        using (var from = Mf.Kind(Mf.Video, Mf.Nv12).Put(Mf.Size, w, h).Put(Mf.Rate, scale, 1000).Put(Mf.Aspect, 1, 1).Put(Mf.Lines, 2)) codes.Takes(from);
        var (own, most) = codes.Needs();
        codes.Tell(0x10000000);
        codes.Tell(0x10000003);

        long First(int n) => (long)Math.Ceiling(n * Length * scale / 1000 - 1e-6);
        var (next, gives, piece) = (First(begins), First(begins), begins);
        var step = (long)(1e10 / scale);
        List<(byte[] Data, int Long, bool Key)> held = [];
        Reel? reel = null;

        void Take()
        {
            while (codes.Take(own, most) is { } got)
            {
                byte[] flow;
                using (got) flow = got.Bytes();
                var (data, sps, pps, key) = Reel.Framed(flow);
                if (reel is null && sps is not null && pps is not null) { reel = new Reel(false, scale, w, h, sps, pps, [], Tier.Rate); Put(-1, reel.Start()); }
                if (gives >= First(piece + 1)) Cut();
                held.Add((data, 1000, key));
                gives++;
            }
        }
        void Cut()
        {
            if (held.Count > 0) Put(piece, Reel.Piece(piece + 1, First(piece) * 1000 + (long)(Length * scale), held));
            held = [];
            piece++;
        }
        bool Show(Mf buffer)
        {
            var n = (int)Math.Floor((next + 1e-6) / (Length * scale / 1000));
            if (!MayGoOn(n)) return false;
            if (next == First(n)) codes.Set("398c1b98-8353-475a-9ef2-8f265d260345", 1);
            using var s = Mf.Sample(buffer, (next - First(begins)) * step, step);
            var code = codes.Give(s);
            if (code == unchecked((int)0xC00D36B5)) { Take(); code = codes.Give(s); }
            Mf.Is(code);
            Take();
            next++;
            return true;
        }

        if (begins > 0) reader.Seek((long)(begins * Length * 1e7));
        Mf? last = null;
        try
        {
            double end = reader.Seconds(), seen = 0;
            while (true)
            {
                var (one, time, done) = reader.Read(Film);
                if (one is not null)
                {
                    using (one)
                    {
                        var at = seen = time / 1e7;
                        while (last is not null && At(next) + 500.0 / scale < at) if (!Show(last)) return;
                        last?.Dispose();
                        last = one.Whole();
                    }
                }
                if (done) break;
            }
            for (var far = 2.0; last is null && begins > 0; far *= 4)
            {
                var back = Math.Max(0, begins * Length - far);
                reader.Seek((long)(back * 1e7));
                while (true) { var (one, _, done) = reader.Read(Film); if (one is not null) using (one) { last?.Dispose(); last = one.Whole(); } if (done) break; }
                if (back == 0) break;
            }
            end = Math.Max(end, seen + 500.0 / scale);
            while (last is not null && At(next) < end - 1e-3) if (!Show(last)) return;
            codes.Tell(1);
            Take();
            Cut();
        }
        finally { last?.Dispose(); }
    }

    private sealed class Flow(WaveFormat of, Func<float[]?> more) : ISampleProvider
    {
        private float[] held = [];
        private int at;
        public WaveFormat WaveFormat => of;
        public int Read(Span<float> to)
        {
            var n = 0;
            while (n < to.Length)
            {
                if (at >= held.Length) { if (more() is not { } next) break; (held, at) = (next, 0); continue; }
                var many = Math.Min(to.Length - n, held.Length - at);
                held.AsSpan(at, many).CopyTo(to[n..]);
                (n, at) = (n + many, at + many);
            }
            return n;
        }
    }

    private void Hear()
    {
        using var reader = Opened(Path, Sound);
        using (var want = Mf.Kind(Mf.Audio, Mf.Float)) reader.Want(Sound, want);
        int hz, channels;
        using (var now = reader.Now(Sound)) (hz, channels) = (now.Int(Mf.Hertz) ?? Hz, now.Int(Mf.Channels) ?? 2);
        var from = begins * Length;
        if (begins > 0) reader.Seek((long)(from * 1e7));
        var (told, done, place, ends) = (false, false, 0.0, reader.Seconds());

        float[]? More()
        {
            while (!done)
            {
                var (one, time, last) = reader.Read(Sound);
                done = last;
                if (one is null) continue;
                byte[] raw;
                using (one) raw = one.Bytes();
                var all = new float[raw.Length / 4];
                Buffer.BlockCopy(raw, 0, all, 0, all.Length * 4);
                var stereo = Mixed(all, channels);
                if (told) return stereo;
                told = true;
                place = time / 1e7 - from;
                if (place > 0) return [.. new float[(int)Math.Min(place * hz, hz * 60.0) * 2], .. stereo];
                var skip = Math.Min(stereo.Length / 2, (int)(-place * hz));
                if (skip * 2 >= stereo.Length) { told = false; continue; }
                return stereo[(skip * 2)..];
            }
            return null;
        }

        ISampleProvider flow = new Flow(WaveFormat.CreateIeeeFloatWaveFormat(hz, 2), More);
        if (hz != Hz) flow = new WdlResamplingSampleProvider(flow, Hz);
        using var codes = Mf.Worker("93af0c51-2275-45d2-a35b-f2ba21caed00");
        using (var takes = Mf.Kind(Mf.Audio, Mf.Pcm).Put(Mf.Depth, 16).Put(Mf.Hertz, Hz).Put(Mf.Channels, 2).Put(Mf.Align, 4).Put(Mf.PerSecond, Hz * 4)) codes.Takes(takes);
        using (var gives = Mf.Kind(Mf.Audio, Mf.Aac).Put(Mf.Depth, 16).Put(Mf.Hertz, Hz).Put(Mf.Channels, 2).Put(Mf.PerSecond, Tier.Rate / 8)) codes.Gives(gives);
        var (own, most) = codes.Needs();
        var reel = new Reel(true, Hz, 0, 0, [], [], [0x11, 0x90], Tier.Rate);
        Put(-1, reel.Start());
        codes.Tell(0x10000000);
        codes.Tell(0x10000003);
        var (piece, sent, primed) = (begins, 0L, false);
        List<(byte[] Data, int Long, bool Key)> held = [];
        void Cut() { if (held.Count > 0) Put(piece, Reel.Piece(piece + 1, (long)(piece + 1) * PerPiece * Frame, held)); held = []; piece++; }
        void Take()
        {
            while (codes.Take(own, most) is { } got)
            {
                byte[] data;
                using (got) data = got.Bytes();
                if (data.Length == 0) continue;
                if (!primed) { primed = true; continue; }
                held.Add((data, Frame, true));
                if (held.Count == PerPiece) Cut();
            }
        }
        var room = new float[Frame * 2];
        while (true)
        {
            var n = flow.Read(room);
            if (n == 0 && from + (double)sent / Hz >= ends - 0.02) break;
            if (!MayGoOn(begins + (int)(sent / (PerPiece * Frame)))) return;
            room.AsSpan(n).Clear();
            var bytes = new byte[room.Length * 2];
            for (var i = 0; i < room.Length; i++) BinaryPrimitives.WriteInt16LittleEndian(bytes.AsSpan(i * 2), (short)Math.Clamp(room[i] * 32767f, -32768f, 32767f));
            using (var s = Mf.Sample(bytes, sent * 10_000_000 / Hz, (long)Frame * 10_000_000 / Hz))
            {
                var code = codes.Give(s);
                if (code == unchecked((int)0xC00D36B5)) { Take(); code = codes.Give(s); }
                Mf.Is(code);
            }
            sent += Frame;
            Take();
        }
        codes.Tell(1);
        Take();
        Cut();
    }

    private static float[] Mixed(float[] all, int channels)
    {
        if (channels == 2) return all;
        var many = all.Length / Math.Max(1, channels);
        var two = new float[many * 2];
        for (var i = 0; i < many; i++)
        {
            var at = i * channels;
            if (channels == 1) { two[i * 2] = two[i * 2 + 1] = all[at]; continue; }
            var (left, right, middle) = (all[at], all[at + 1], channels > 2 ? all[at + 2] * 0.707f : 0);
            for (var c = 4; c < channels; c++) if (c % 2 == 0) left += all[at + c] * 0.5f; else right += all[at + c] * 0.5f;
            (two[i * 2], two[i * 2 + 1]) = ((left + middle) * 0.6f, (right + middle) * 0.6f);
        }
        return two;
    }

    public static JsonObject About(string path)
    {
        Mf.Begin();
        using var how = Mf.Notes(2).Put(Mf.Shapes, 1).Put(Mf.Chips, 1);
        using var reader = Mf.Reader(path, how)!;
        var (seen, about, long_) = (Seen(reader), new JsonObject { ["piece"] = Length }, reader.Seconds());
        using var heard = reader.Native(Sound);
        if (long_ <= 0 || seen is null && heard is null) throw new Trouble("That film couldn’t be read.");
        static JsonArray List(IEnumerable<JsonObject> all) => new([.. all]);
        if (heard is not null)
        {
            about["sound"] = long_;
            about["sounds"] = List((seen is null ? Tier.Sounds : Tier.Sounds.Take(2)).Select(t => new JsonObject { ["id"] = t.Id, ["rate"] = t.Rate, ["channels"] = t.Side }));
        }
        if (seen is { } s)
        {
            using (var want = Mf.Kind(Mf.Video, Mf.Nv12)) reader.Want(Film, want);
            var rate = s.Rate > 0 ? s.Rate : new FileInfo(path).Length * 8 / long_;
            about["film"] = long_;
            about["hevc"] = false;
            about["films"] = List(Tier.Offered(s.Wide, s.High, rate, s.Fps).Select(t =>
            {
                var (w, h) = s.Turn is 90 or 270 ? t.Fits(s.High, s.Wide) : t.Fits(s.Wide, s.High);
                return new JsonObject { ["id"] = t.Id, ["rate"] = t.Rate, ["width"] = w, ["height"] = h, ["fps"] = Tier.Pace(s.Fps, t.Fps) };
            }));
        }
        return about;
    }
}

internal sealed class Films
{
    public const string Argument = "--films";
    private const int Most = 6;
    private static readonly long Room = Math.Min(160_000_000, GC.GetGCMemoryInfo().TotalAvailableMemoryBytes / 64);
    private readonly List<Cutter> cutters = [];
    private readonly Dictionary<string, (byte[] Data, long Used)> kept = [];
    private readonly Lock @lock = new();
    private long size, turn;

    private static string Key(string path, DateTime of, Tier tier, int n) => $"{path}|{of.Ticks}|{tier.Id}|{n}";

    private void Keep(string key, byte[] data)
    {
        lock (@lock)
        {
            if (kept.TryGetValue(key, out var old)) size -= old.Data.Length;
            kept[key] = (data, ++turn);
            size += data.Length;
            while (size > Room && kept.Count > 1) { var least = kept.MinBy(k => k.Value.Used); size -= least.Value.Data.Length; kept.Remove(least.Key); }
        }
    }

    private async Task<byte[]> Piece(string path, Tier tier, int n, int near)
    {
        var of = File.GetLastWriteTimeUtc(path);
        var key = Key(path, of, tier, n);
        for (var tries = 0; tries < 8; tries++)
        {
            Cutter? mine;
            lock (@lock)
            {
                if (kept.TryGetValue(key, out var known)) { kept[key] = (known.Data, ++turn); return known.Data; }
                mine = cutters.FirstOrDefault(c => c.Path == path && c.Of == of && c.Tier.Id == tier.Id && c.Covers(n));
                if (mine is null)
                {
                    foreach (var old in cutters.Where(c => c.Path == path && c.Tier.Id == tier.Id).ToList()) { old.Stop(); cutters.Remove(old); }
                    while (cutters.Count >= Most && cutters.MinBy(c => c.Used) is { } least) { least.Stop(); cutters.Remove(least); }
                    cutters.Add(mine = new Cutter(path, of, tier, n < 0 ? near : n, (i, data) => Keep(Key(path, of, tier, i), data)));
                }
            }
            if (mine.Ask(n) is not { } asked) continue;
            try
            {
                var data = await asked;
                if (n < 0) Keep(key, data);
                return data;
            }
            catch (TaskCanceledException) { }
        }
        throw new Trouble("That film couldn’t be read.");
    }

    private void Leave(string path) { lock (@lock) foreach (var old in cutters.Where(c => c.Path == path).ToList()) { old.Stop(); cutters.Remove(old); } }

    public static void Run()
    {
        var films = new Films();
        using var to = Console.OpenStandardOutput();
        void Answer(uint id, byte kind, byte[] data)
        {
            var head = new byte[9];
            BinaryPrimitives.WriteUInt32BigEndian(head, (uint)data.Length + 5);
            BinaryPrimitives.WriteUInt32BigEndian(head.AsSpan(4), id);
            head[8] = kind;
            lock (films) try { to.Write(head); to.Write(data); to.Flush(); } catch (IOException) { Environment.Exit(0); }
        }
        async Task Do(JsonObject words, uint id, string path)
        {
            try
            {
                switch (words.Text("do"))
                {
                    case "about": Answer(id, 2, Encoding.UTF8.GetBytes((await Task.Run(() => Cutter.About(path))).ToJsonString())); break;
                    case "piece":
                        var (n, near) = (words.Whole("n") ?? 0, words.Whole("near") ?? 0);
                        if (Tier.Named(words.Text("tier")) is not { } tier || n is < -1 or >= 1_000_000 || near is < 0 or >= 1_000_000) throw new Trouble("That part isn’t there.");
                        Answer(id, 1, await films.Piece(path, tier, n, near));
                        break;
                    default: throw new Trouble("That can’t be done.");
                }
            }
            catch (Exception e) when (e is not OutOfMemoryException) { Answer(id, 3, Encoding.UTF8.GetBytes(e is Trouble ? e.Message : e is Gone { Code: unchecked((int)0xC00D5212) or unchecked((int)0xC00D36B4) } ? "This PC has no codec for that film." : "That couldn’t be opened.")); }
        }
        using var from = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false));
        while (from.ReadLine() is { } line)
        {
            if (Json.Read(line) is not { } words || words.Text("path") is not { Length: > 0 } path || words["id"] is not JsonValue v || !v.TryGetValue(out uint id)) continue;
            if (words.Text("do") == "leave") films.Leave(path); else _ = Task.Run(() => Do(words, id, path));
        }
        Environment.Exit(0);
    }
}
