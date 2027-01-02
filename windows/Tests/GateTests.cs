using System.Net;
using System.Net.Sockets;
using System.Text;

namespace Eevee.Tests;

public class GateTests
{
    private static async Task<(string Head, Socket To)> Asks(Gate gate, string line)
    {
        var s = new Socket(SocketType.Stream, ProtocolType.Tcp);
        await s.ConnectAsync(IPAddress.Loopback, gate.Port);
        await s.SendAsync(Encoding.ASCII.GetBytes(line + "\r\nHost: x\r\n\r\n"));
        return (await Reads(s), s);
    }

    private static async Task<string> Reads(Socket s)
    {
        var room = new byte[4096];
        var n = await s.ReceiveAsync(room).WaitAsync(TimeSpan.FromSeconds(10));
        return Encoding.ASCII.GetString(room, 0, n);
    }

    private static TcpListener Door(out int port) { var d = new TcpListener(IPAddress.Loopback, 0); d.Start(); port = ((IPEndPoint)d.LocalEndpoint).Port; return d; }

    [Fact]
    public async Task ThisPcAndTheHomeNetworkStayShut()
    {
        var home = Door(out var port);
        using var gate = new Gate(finds: h => Task.FromResult(new[] { IPAddress.Parse(h == "mixed.example.com" ? "93.184.215.14" : "127.0.0.1"), IPAddress.Parse("192.168.1.1") }));
        foreach (var line in new[] { $"CONNECT 127.0.0.1:{port} HTTP/1.1", $"CONNECT localhost:{port} HTTP/1.1", $"CONNECT [::1]:{port} HTTP/1.1", "CONNECT 192.168.1.1:80 HTTP/1.1", $"CONNECT rebinds.example.com:{port} HTTP/1.1", "CONNECT mixed.example.com:443 HTTP/1.1", $"GET http://127.0.0.1:{port}/ HTTP/1.1", "GET http://example.com/ HTTP/1.1", "CONNECT me@example.com:443 HTTP/1.1", "CONNECT example.com HTTP/1.1", "CONNECT example.com:0 HTTP/1.1", "nonsense" })
        {
            var (said, s) = await Asks(gate, line);
            using (s) Assert.StartsWith("HTTP/1.1 403", said);
        }
        Assert.False(home.Pending());
        home.Stop();
    }

    [Fact]
    public async Task EverythingElseGoesThroughBothWays()
    {
        var there = Door(out var port);
        using var gate = new Gate(finds: _ => Task.FromResult(new[] { IPAddress.Loopback }), inside: _ => false);
        var (said, s) = await Asks(gate, $"CONNECT shop.example.com:{port} HTTP/1.1");
        using var far = await there.AcceptSocketAsync().WaitAsync(TimeSpan.FromSeconds(10));
        Assert.StartsWith("HTTP/1.1 200", said);
        await s.SendAsync("hello"u8.ToArray());
        Assert.Equal("hello", await Reads(far));
        await far.SendAsync("and back"u8.ToArray());
        Assert.Equal("and back", await Reads(s));
        far.Dispose();
        Assert.Equal("", await Reads(s));
        s.Dispose();
        there.Stop();
    }

    [Fact]
    public async Task AnOfficesOwnProxyIsUsed()
    {
        var desk = Door(out var port);
        using var gate = new Gate(_ => new Uri($"http://127.0.0.1:{port}"), _ => throw new SocketException());
        using var s = new Socket(SocketType.Stream, ProtocolType.Tcp);
        await s.ConnectAsync(IPAddress.Loopback, gate.Port);
        await s.SendAsync("CONNECT shop.example.com:443 HTTP/1.1\r\n\r\n"u8.ToArray());
        using var at = await desk.AcceptSocketAsync().WaitAsync(TimeSpan.FromSeconds(10));
        Assert.StartsWith("CONNECT shop.example.com:443 HTTP/1.1", await Reads(at));
        await at.SendAsync("HTTP/1.1 200 OK\r\n\r\n"u8.ToArray());
        Assert.StartsWith("HTTP/1.1 200 OK", await Reads(s));
        desk.Stop();
    }

    [Fact]
    public async Task AClosedPageLetsGoOfItsServer()
    {
        var there = Door(out var port);
        using var gate = new Gate(finds: _ => Task.FromResult(new[] { IPAddress.Loopback }), inside: _ => false) { Lingers = TimeSpan.FromMilliseconds(200) };
        var (_, s) = await Asks(gate, $"CONNECT shop.example.com:{port} HTTP/1.1");
        using var far = await there.AcceptSocketAsync().WaitAsync(TimeSpan.FromSeconds(10));
        s.Dispose();
        Assert.Equal("", await Reads(far));
        var gone = false;
        for (var i = 0; i < 200 && !gone; i++) { try { await far.SendAsync("more"u8.ToArray()); await Task.Delay(25); } catch (SocketException) { gone = true; } }
        Assert.True(gone);
        there.Stop();
    }

    [Fact]
    public void AHomeAddressInAnotherCoatIsStillAtHome()
    {
        foreach (var at in new[] { "2002:c0a8:0101::1", "2002:7f00:0001::", "::ffff:10.0.0.1", "64:ff9b::192.168.0.1" }) Assert.True(Rules.Inside(IPAddress.Parse(at).GetAddressBytes()), at);
        Assert.False(Rules.Inside(IPAddress.Parse("2002:5db8:d822::1").GetAddressBytes()) || Rules.Inside(IPAddress.Parse("2606:4700::1111").GetAddressBytes()));
    }
}
