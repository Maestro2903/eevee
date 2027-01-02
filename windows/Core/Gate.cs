using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;

namespace Eevee;

public sealed class Gate : IDisposable
{
    private const int Most = 16_384;
    public TimeSpan Lingers { get; init; } = TimeSpan.FromSeconds(8);
    private readonly TcpListener door = new(IPAddress.Loopback, 0);
    private readonly Func<string, Task<IPAddress[]>> finds;
    private readonly Func<Uri, Uri?> office;
    private readonly Func<IPAddress, bool> inside;
    private readonly CancellationTokenSource shut = new();

    public Gate(Func<Uri, Uri?>? office = null, Func<string, Task<IPAddress[]>>? finds = null, Func<IPAddress, bool>? inside = null)
    {
        (this.office, this.finds, this.inside) = (office ?? (_ => null), finds ?? (h => Dns.GetHostAddressesAsync(h)), inside ?? (a => Rules.Inside(a.GetAddressBytes()) || AtHome(a)));
        door.Start(200);
        _ = Task.Run(Open);
    }

    private sealed record Homes(DateTime At, List<byte[]> All);
    private static volatile Homes homes = new(DateTime.MinValue, []);

    private static IEnumerable<byte[]> Own()
    {
        NetworkInterface[] all;
        try { all = NetworkInterface.GetAllNetworkInterfaces(); } catch (Exception e) when (e is NetworkInformationException or PlatformNotSupportedException) { yield break; }
        foreach (var n in all)
        {
            List<byte[]> its;
            try { its = [.. n.GetIPProperties().UnicastAddresses.Where(u => u.Address.AddressFamily == AddressFamily.InterNetworkV6).Select(u => u.Address.GetAddressBytes()[..8])]; }
            catch (Exception e) when (e is NetworkInformationException or PlatformNotSupportedException) { continue; }
            foreach (var one in its) yield return one;
        }
    }

    private static bool AtHome(IPAddress a)
    {
        if (a.AddressFamily != AddressFamily.InterNetworkV6 || a.IsIPv4MappedToIPv6) return false;
        var now = homes;
        if (DateTime.UtcNow - now.At > TimeSpan.FromSeconds(20)) homes = now = new(DateTime.UtcNow, [.. Own()]);
        var its = a.GetAddressBytes();
        return now.All.Any(h => h.AsSpan().SequenceEqual(its.AsSpan(0, 8)));
    }

    public int Port => ((IPEndPoint)door.LocalEndpoint).Port;

    private async Task Open()
    {
        while (!shut.IsCancellationRequested)
            try { _ = Serve(await door.AcceptSocketAsync(shut.Token)); }
            catch (SocketException) when (!shut.IsCancellationRequested) { await Task.Delay(50); }
            catch (Exception e) when (e is OperationCanceledException or SocketException or ObjectDisposedException or InvalidOperationException) { return; }
    }

    private async Task Serve(Socket from)
    {
        using var near = from;
        (Socket To, bool Direct)? got = null;
        try
        {
            near.NoDelay = true;
            using var patience = CancellationTokenSource.CreateLinkedTokenSource(shut.Token);
            patience.CancelAfter(TimeSpan.FromSeconds(25));
            var (head, rest) = await Head(near, patience.Token);
            var words = head.Split("\r\n")[0].Split(' ');
            if (words.Length != 3 || words[0] != "CONNECT" || Place(words[1]) is not { } to) { await Say(near, "403 Forbidden", patience.Token); return; }
            got = await Reach(to, patience.Token);
            if (got is null) { await Say(near, "403 Forbidden", patience.Token); return; }
            var far = got.Value.To;
            if (got.Value.Direct) await Say(near, "200 Connection established", patience.Token);
            if (rest.Length > 0) await far.SendAsync(rest, patience.Token);
            Task up = Pour(near, far), down = Pour(far, near);
            await Task.WhenAny(up, down);
            await Task.WhenAny(Task.WhenAll(up, down), Task.Delay(Lingers, shut.Token));
        }
        catch (Exception e) when (e is SocketException or IOException or OperationCanceledException or ObjectDisposedException) { }
        finally { got?.To.Dispose(); }
    }

    public static (string Host, int Port)? Place(string text)
    {
        var at = text.LastIndexOf(':');
        if (at <= 0 || !int.TryParse(text[(at + 1)..], out var port) || port is < 1 or > 65535) return null;
        var host = text[..at];
        return host.All(c => char.IsAsciiLetterOrDigit(c) || c is '.' or '-' or '_') && Rules.Openable($"https://{host}:{port}/") ? (host, port) : null;
    }

    private static async Task<(string, byte[])> Head(Socket from, CancellationToken until)
    {
        var (room, got) = (new byte[Most], 0);
        while (got < Most)
        {
            var n = await from.ReceiveAsync(room.AsMemory(got), until);
            if (n == 0) break;
            got += n;
            if (room.AsSpan(0, got).IndexOf("\r\n\r\n"u8) is >= 0 and var end) return (Encoding.ASCII.GetString(room, 0, end), room[(end + 4)..got]);
        }
        return ("", []);
    }

    private static async Task Say(Socket to, string what, CancellationToken until) => await to.SendAsync(Encoding.ASCII.GetBytes($"HTTP/1.1 {what}\r\n{(what.StartsWith("200", StringComparison.Ordinal) ? "" : "Content-Length: 0\r\nConnection: close\r\n")}\r\n"), until);

    private async Task<(Socket To, bool Direct)?> Reach((string Host, int Port) to, CancellationToken until)
    {
        IPAddress[] all;
        try { all = await finds(to.Host).WaitAsync(until); } catch (Exception e) when (e is SocketException or ArgumentException) { all = []; }
        if (all.Any(inside)) return null;
        if (office(new Uri($"https://{to.Host}:{to.Port}/")) is { Scheme: "http" } through)
        {
            var desk = new Socket(SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
            try
            {
                await desk.ConnectAsync(through.Host, through.Port, until);
                await desk.SendAsync(Encoding.ASCII.GetBytes($"CONNECT {to.Host}:{to.Port} HTTP/1.1\r\nHost: {to.Host}:{to.Port}\r\n\r\n"), until);
                return (desk, false);
            }
            catch (Exception e) when (e is SocketException or OperationCanceledException) { desk.Dispose(); return null; }
        }
        foreach (var one in all)
        {
            var far = new Socket(one.AddressFamily, SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
            try
            {
                using var patience = CancellationTokenSource.CreateLinkedTokenSource(until);
                patience.CancelAfter(TimeSpan.FromSeconds(8));
                await far.ConnectAsync(new IPEndPoint(one, to.Port), patience.Token);
                return (far, true);
            }
            catch (Exception e) when (e is SocketException or OperationCanceledException) { far.Dispose(); if (until.IsCancellationRequested) return null; }
        }
        return null;
    }

    private async Task Pour(Socket from, Socket to)
    {
        var room = new byte[1 << 16];
        try
        {
            while (await from.ReceiveAsync(room.AsMemory(), shut.Token) is > 0 and var n)
                for (var at = 0; at < n;) at += await to.SendAsync(room.AsMemory(at, n - at), shut.Token);
            to.Shutdown(SocketShutdown.Send);
        }
        catch (Exception e) when (e is SocketException or ObjectDisposedException or OperationCanceledException) { from.Dispose(); to.Dispose(); }
    }

    public void Dispose() { shut.Cancel(); door.Stop(); }
}
