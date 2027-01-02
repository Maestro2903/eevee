using System.Diagnostics;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using System.Threading.Channels;

namespace Eevee;

public interface IBrain
{
    event Action<JsonObject>? Came;
    event Action? Ended;
    Task Start(JsonObject config);
    void Stop();
    void Send(string type, JsonObject? data = null);
    void Write(string talk, Action ended);
    ILine Talk(string talk, Call call, Action<byte[]> sound, Action hush, Action ended);
}

public sealed class BrainMissing() : Exception("Eevee’s brain is missing. Install Eevee again.");
public sealed class BrainSilent(string log) : Exception($"Eevee’s brain didn’t start. The log is at {log}.");

public sealed class Brain(string python, string folder, string log, Action<Action> main, string script = "", IReadOnlyDictionary<string, string>? more = null) : IBrain
{
    private const int Most = 16 * 1024 * 1024;
    private static readonly string[] Kept = ["HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "LANG", "TEMP", "TMP", "SystemRoot", "SystemDrive", "USERPROFILE", "USERNAME", "LOCALAPPDATA", "APPDATA", "ProgramData", "ProgramFiles", "ProgramFiles(x86)", "ProgramW6432", "CommonProgramFiles", "CommonProgramFiles(x86)", "CommonProgramW6432", "OS", "ComSpec", "PATHEXT", "NUMBER_OF_PROCESSORS", "PROCESSOR_ARCHITECTURE", "HOMEDRIVE", "HOMEPATH", "windir", "PUBLIC", "COMPUTERNAME"];

    private readonly string token = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
    private Process? process;
    private CancellationTokenSource? life;
    private Channel<string>? going;
    private int port;

    public event Action<JsonObject>? Came;
    public event Action? Ended;

    public async Task Start(JsonObject config)
    {
        Stop();
        if (!File.Exists(python)) throw new BrainMissing();
        var begins = new ProcessStartInfo(python) { WorkingDirectory = folder, UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true, StandardInputEncoding = new UTF8Encoding(false), StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8 };
        foreach (var a in script.Length > 0 ? [script] : new[] { "-m", "eevee_brain" }) begins.ArgumentList.Add(a);
        var kept = Kept.Select(n => (n, v: Environment.GetEnvironmentVariable(n))).Where(x => x.v is not null).ToList();
        begins.Environment.Clear();
        foreach (var (n, v) in kept) begins.Environment[n] = v;
        foreach (var (n, v) in new Dictionary<string, string>(more ?? new Dictionary<string, string>()) { ["PYTHONUTF8"] = "1", ["PYTHONDONTWRITEBYTECODE"] = "1", ["PYTHONNOUSERSITE"] = "1" }) begins.Environment[n] = v;

        var p = Process.Start(begins) ?? throw new BrainMissing();
        var alive = new CancellationTokenSource();
        (process, life) = (p, alive);
        _ = Task.Run(() => Keep(p));
        config["token"] = token;
        try
        {
            await p.StandardInput.WriteLineAsync(config.ToJsonString());
            await p.StandardInput.FlushAsync();
            using var late = CancellationTokenSource.CreateLinkedTokenSource(alive.Token);
            late.CancelAfter(TimeSpan.FromSeconds(90));
            var hello = await p.StandardOutput.ReadLineAsync(late.Token);
            port = hello is null ? 0 : Json.Read(hello)?.Whole("port") ?? 0;
        }
        catch (Exception e) when (e is IOException or OperationCanceledException) { port = 0; }
        if (process != p) throw new OperationCanceledException();
        if (port == 0) { Stop(); throw new BrainSilent(log); }
        var socket = await Open("control", alive.Token);
        var out_ = Channel.CreateUnbounded<string>();
        going = out_;
        _ = Task.Run(() => Pass(socket, out_.Reader, alive.Token));
        _ = Task.Run(() => Listen(socket, p, alive));
    }

    private void Keep(Process p)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(log)!);
            var into = log;
            try { if (File.Exists(log)) File.Move(log, Path.ChangeExtension(log, ".previous.log"), true); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { into = Path.ChangeExtension(log, $".{p.Id}.log"); }
            using var to = new StreamWriter(new FileStream(into, FileMode.Create, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete)) { AutoFlush = true };
            while (p.StandardError.ReadLine() is { } line) to.WriteLine(line);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { while (p.StandardError.ReadLine() is not null) { } }
    }

    private async Task<ClientWebSocket> Open(string what, CancellationToken until, params (string, string)[] headers)
    {
        var socket = new ClientWebSocket();
        socket.Options.Proxy = null;
        socket.Options.SetRequestHeader("Authorization", $"Bearer {token}");
        foreach (var (n, v) in headers) socket.Options.SetRequestHeader(n, v);
        await socket.ConnectAsync(new Uri($"ws://127.0.0.1:{port}/{what}"), until);
        return socket;
    }

    private static async Task Pass(ClientWebSocket socket, ChannelReader<string> from, CancellationToken until)
    {
        try { await foreach (var text in from.ReadAllAsync(until)) await socket.SendAsync(Encoding.UTF8.GetBytes(text), WebSocketMessageType.Text, true, until); }
        catch (Exception e) when (e is WebSocketException or OperationCanceledException or ObjectDisposedException or InvalidOperationException) { }
    }

    private static async IAsyncEnumerable<(byte[]? Bytes, string? Text)> Parts(WebSocket socket, [System.Runtime.CompilerServices.EnumeratorCancellation] CancellationToken until)
    {
        var piece = new byte[64 * 1024];
        using var whole = new MemoryStream();
        while (true)
        {
            bool isText;
            try
            {
                var got = await socket.ReceiveAsync(piece.AsMemory(), until);
                if (got.MessageType == WebSocketMessageType.Close || whole.Length + got.Count > Most) yield break;
                whole.Write(piece, 0, got.Count);
                if (!got.EndOfMessage) continue;
                isText = got.MessageType == WebSocketMessageType.Text;
            }
            catch (Exception e) when (e is WebSocketException or OperationCanceledException or ObjectDisposedException) { yield break; }
            var all = whole.ToArray();
            whole.SetLength(0);
            yield return isText ? (null, Encoding.UTF8.GetString(all)) : (all, null);
        }
    }

    public static async IAsyncEnumerable<string> Read(WebSocket socket, [System.Runtime.CompilerServices.EnumeratorCancellation] CancellationToken until)
    {
        await foreach (var (_, text) in Parts(socket, until)) if (text is not null) yield return text;
    }

    private async Task Listen(ClientWebSocket socket, Process p, CancellationTokenSource alive)
    {
        using (socket) await foreach (var text in Read(socket, alive.Token)) if (Json.Read(text) is { } e) main(() => { if (process == p) Came?.Invoke(e); });
        main(() => { if (process == p) { Stop(); Ended?.Invoke(); } });
    }

    public void Send(string type, JsonObject? data = null)
    {
        var all = data?.DeepClone().AsObject() ?? [];
        all["type"] = type;
        going?.Writer.TryWrite(all.ToJsonString());
    }

    public void Write(string talk, Action ended)
    {
        if (life is not { } alive) { ended(); return; }
        _ = Task.Run(async () =>
        {
            try
            {
                using var socket = await Open("voice", alive.Token, talk.Length > 0 ? [("X-Eevee-Mode", "written"), ("X-Eevee-Talk", talk)] : [("X-Eevee-Mode", "written")]);
                await foreach (var _ in Read(socket, alive.Token)) { }
            }
            catch (Exception e) when (e is WebSocketException or OperationCanceledException) { }
            main(ended);
        });
    }

    private sealed class Line(CancellationToken until) : ILine
    {
        private readonly CancellationTokenSource life = CancellationTokenSource.CreateLinkedTokenSource(until);
        public Channel<byte[]> Going { get; } = Channel.CreateBounded<byte[]>(new BoundedChannelOptions(1500) { FullMode = BoundedChannelFullMode.DropOldest });
        public CancellationToken Until => life.Token;
        public void Send(byte[] sound) => Going.Writer.TryWrite(sound);
        public void Close() { Going.Writer.TryComplete(); life.Cancel(); }
    }

    public ILine Talk(string talk, Call call, Action<byte[]> sound, Action hush, Action ended)
    {
        var line = new Line(life?.Token ?? new CancellationToken(true));
        _ = Task.Run(async () =>
        {
            try
            {
                var heads = new List<(string, string)>();
                if (talk.Length > 0) heads.Add(("X-Eevee-Talk", talk));
                if (call != Call.No) heads.Add(("X-Eevee-Woke", call == Call.Maybe ? "maybe" : "yes"));
                using var socket = await Open("voice", line.Until, [.. heads]);
                var up = Task.Run(async () => { try { await foreach (var piece in line.Going.Reader.ReadAllAsync(line.Until)) await socket.SendAsync(piece, WebSocketMessageType.Binary, true, line.Until); } catch (Exception e) when (e is WebSocketException or OperationCanceledException or ObjectDisposedException or InvalidOperationException) { } });
                await foreach (var (bytes, text) in Parts(socket, line.Until)) if (bytes is not null) sound(bytes); else if (text!.Contains("flush", StringComparison.Ordinal)) hush();
                line.Close();
                await up;
            }
            catch (Exception e) when (e is WebSocketException or OperationCanceledException) { }
            main(ended);
        });
        return line;
    }

    public void Stop()
    {
        var (p, alive) = (process, life);
        (process, life, port) = (null, null, 0);
        going?.Writer.TryComplete();
        going = null;
        alive?.Cancel();
        if (p is null) return;
        _ = Task.Run(async () =>
        {
            try { p.StandardInput.Close(); } catch (IOException) { }
            using var late = new CancellationTokenSource(TimeSpan.FromSeconds(4));
            try { await p.WaitForExitAsync(late.Token); } catch (OperationCanceledException) { try { p.Kill(true); } catch (InvalidOperationException) { } }
            p.Dispose();
        });
    }
}
