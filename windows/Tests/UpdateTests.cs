using System.Net;
using System.Security.Cryptography;
using System.Text.Json.Nodes;
using Xunit;

namespace Eevee.Tests;

public class UpdateTests
{
    private sealed class Hub(ECDsa key, string version, byte[] file) : HttpMessageHandler
    {
        public byte[]? Sends { get; set; }
        public string? Signs { get; set; }
        public Stream? Stops { get; set; }
        public string Maker => Convert.ToBase64String(key.ExportSubjectPublicKeyInfo());
        public string At { get; set; } = Release.Place;
        private string Sha => Convert.ToHexStringLower(SHA256.HashData(file));

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage r, CancellationToken until)
        {
            var (at, name) = (r.RequestUri!.ToString(), $"Eevee-{version}-Windows-x64.exe");
            HttpContent body = at.EndsWith("/latest") ? new StringContent(new JsonObject
            {
                ["tag_name"] = "v" + version,
                ["assets"] = new JsonArray(new JsonObject { ["name"] = name, ["digest"] = "sha256:" + Sha, ["browser_download_url"] = $"{At}v{version}/{name}" }, new JsonObject { ["name"] = name + ".sig", ["browser_download_url"] = $"{At}v{version}/{name}.sig" }),
            }.ToJsonString()) : at.EndsWith(".sig") ? new StringContent(Convert.ToBase64String(key.SignData(Release.Says(Signs ?? version, Sha), HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence))) : Stops is not null ? new StreamContent(Stops) : new ByteArrayContent(Sends ?? file);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = body });
        }
    }

    private static (Updates It, Hub Hub, List<string> Ran) Made(string version = "0.34.0")
    {
        var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var (hub, ran) = (new Hub(key, version, [.. "an installer"u8]), new List<string>());
        return (new Updates("0.33.0", "x64", Path.Combine(Path.GetTempPath(), "eevee-" + Guid.NewGuid().ToString("N")), new Prefs(), ran.Add, hub, Convert.ToBase64String(key.ExportSubjectPublicKeyInfo()), _ => long.MaxValue), hub, ran);
    }

    [Fact]
    public async Task ANewVersionIsInstalledWhenNothingGoesOn()
    {
        var (it, _, ran) = Made();
        await it.Tick(() => false);
        Assert.True(it.State is UpdateState.Found { Release.Version: "0.34.0" } && ran.Count == 0);
        await it.Tick(() => true);
        Assert.Equal("an installer", File.ReadAllText(ran.Single()));
        Directory.Delete(Path.GetDirectoryName(ran[0])!, true);
    }

    [Fact]
    public async Task AFullDiskStopsItBeforeAnythingIsReplaced()
    {
        var (_, hub, ran) = Made();
        var it = new Updates("0.33.0", "x64", Path.Combine(Path.GetTempPath(), "eevee-" + Guid.NewGuid().ToString("N")), new Prefs(), ran.Add, hub, free: _ => 900_000_000);
        await it.Check();
        await it.Install();
        Assert.True(ran.Count == 0 && it.State is UpdateState.Failed { Why: var why } && why.Contains("free space"));
    }

    [Fact]
    public async Task ItWaitsWhenSomethingBeganMeanwhile()
    {
        var (it, _, ran) = Made();
        await it.Check();
        await it.Install(() => false);
        Assert.True(ran.Count == 0 && it.State is UpdateState.Found);
    }

    [Theory]
    [InlineData("damaged")]
    [InlineData("other key")]
    [InlineData("older signature")]
    public async Task NothingElseIsEverRun(string how)
    {
        var (it, hub, ran) = Made();
        if (how == "damaged") hub.Sends = [.. "something else"u8];
        if (how == "older signature") hub.Signs = "0.30.0";
        if (how == "other key") it = new Updates("0.33.0", "x64", Path.Combine(Path.GetTempPath(), "eevee-" + Guid.NewGuid().ToString("N")), new Prefs(), ran.Add, hub);
        await it.Check();
        await it.Install();
        Assert.True(ran.Count == 0 && it.State is UpdateState.Failed);
    }

    [Fact]
    public async Task OnlyEeveesOwnReleasesCount()
    {
        var (it, hub, _) = Made();
        hub.At = "https://github.com/someone/else/releases/download/";
        await it.Check();
        Assert.IsType<UpdateState.Failed>(it.State);
        await Made("0.33.0").It.Check();
        Assert.True(Release.Newer("0.10.0", "0.9.9") && !Release.Newer("0.33", "0.33.0") && !Release.Newer("x", "0.1"));
        Assert.Null(Release.Of(new JsonObject { ["tag_name"] = "v1.0.0/../x" }, "x64"));
    }

    private sealed class Stuck : Stream
    {
        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => 0; set => throw new NotSupportedException(); }
        public override void Flush() { }
        public override int Read(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken until = default) { await Task.Delay(Timeout.Infinite, until); return 0; }
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
    }

    [Fact]
    public async Task ALineThatStallsEndsTheUpdate()
    {
        var (_, hub, ran) = Made();
        hub.Stops = new Stuck();
        var it = new Updates("0.33.0", "x64", Path.Combine(Path.GetTempPath(), "eevee-" + Guid.NewGuid().ToString("N")), new Prefs(), ran.Add, hub, hub.Maker, _ => long.MaxValue) { Stalls = TimeSpan.FromMilliseconds(300) };
        await it.Check();
        await it.Install().WaitAsync(TimeSpan.FromSeconds(20));
        Assert.True(ran.Count == 0 && it.State is UpdateState.Failed);
    }

    [Fact]
    public async Task AnUpdateThatFailedIsNotTriedAgainByItselfTheSameDay()
    {
        var (_, hub, ran) = Made();
        var prefs = new Prefs();
        Updates Opened() => new("0.33.0", "x64", Path.Combine(Path.GetTempPath(), "eevee-" + Guid.NewGuid().ToString("N")), prefs, ran.Add, hub, hub.Maker, _ => long.MaxValue);
        await Opened().Tick(() => true);
        var again = Opened();
        await again.Tick(() => true);
        Assert.True(ran.Count == 1 && again.State is UpdateState.Found);
        await again.Install();
        Assert.Equal(2, ran.Count);
        prefs.Set("updateTriedAt", (double)DateTimeOffset.UtcNow.AddDays(-2).ToUnixTimeSeconds());
        await Opened().Tick(() => true);
        Assert.Equal(3, ran.Count);
    }
}
