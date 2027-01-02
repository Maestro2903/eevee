using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Eevee;

public sealed partial record Release(string Version, string Installer, string Signature, string Sha)
{
    public const string Place = "https://github.com/Maestro2903/eevee/releases/download/";
    public const string Key = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE5H88MZIQqMC4jjIJbWXyxzQe77C5u2HrMR9yVCGRF27VQsOti0sLmCJzc7TOWkLo9xkSV1h8pRP8tJUWBh8xQg==";
    [GeneratedRegex(@"\Av\d+(\.\d+){1,3}\z", RegexOptions.ECMAScript)] private static partial Regex Tag();
    [GeneratedRegex(@"\Asha256:[0-9a-f]{64}\z")] private static partial Regex Digest();

    public static Release? Of(JsonObject d, string kind)
    {
        var tag = d.Text("tag_name");
        if (d.Yes("draft") || d.Yes("prerelease") || !Tag().IsMatch(tag)) return null;
        var name = $"Eevee-{tag[1..]}-Windows-{kind}.exe";
        string? At(string file) => d.Objects("assets").FirstOrDefault(a => a.Text("name") == file)?.Text("browser_download_url") is { } url && url == $"{Place}{tag}/{file}" ? url : null;
        var digest = d.Objects("assets").FirstOrDefault(a => a.Text("name") == name)?.Text("digest") ?? "";
        return At(name) is { } installer && At(name + ".sig") is { } sig && Digest().IsMatch(digest) ? new(tag[1..], installer, sig, digest[7..]) : null;
    }

    public static bool Newer(string a, string b)
    {
        static int[] Parts(string v) => [.. v.Split('.').Select(p => int.TryParse(p, out var n) ? n : 0), 0, 0, 0, 0];
        return Parts(a).Take(4).Zip(Parts(b)).Select(x => x.First.CompareTo(x.Second)).FirstOrDefault(c => c != 0) > 0;
    }

    public static byte[] Says(string version, string sha) => Encoding.UTF8.GetBytes($"eevee windows update 1\n{version}\n{sha}");

    public static bool Made(string version, string sha, string signature, string maker = Key)
    {
        try
        {
            using var key = ECDsa.Create();
            key.ImportSubjectPublicKeyInfo(Convert.FromBase64String(maker), out _);
            return key.VerifyData(Says(version, sha), Convert.FromBase64String(signature.Trim()), HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence);
        }
        catch (Exception e) when (e is CryptographicException or FormatException) { return false; }
    }
}

public abstract record UpdateState
{
    public sealed record Resting : UpdateState;
    public sealed record Checking : UpdateState;
    public sealed record Newest : UpdateState;
    public sealed record Found(Release Release) : UpdateState;
    public sealed record Getting(string Version) : UpdateState;
    public sealed record Failed(string Why) : UpdateState;
}

public sealed class Updates(string version, string kind, string folder, Prefs prefs, Action<string> run, HttpMessageHandler? through = null, string? maker = null, Func<string, long>? free = null)
{
    private readonly Func<string, long> room = free ?? (at => new DriveInfo(Path.GetPathRoot(Path.GetFullPath(at))!).AvailableFreeSpace);
    private const long Most = 1_500_000_000, Needs = 1_600_000_000;
    private readonly HttpClient web = new(through ?? new SocketsHttpHandler()) { Timeout = TimeSpan.FromMinutes(30), DefaultRequestHeaders = { { "User-Agent", "Eevee" } } };
    private DateTime asked = DateTime.MinValue;

    public event Action? Changed;
    public UpdateState State { get; private set; } = new UpdateState.Resting();
    public string Version => version;
    public bool Itself { get => prefs.Yes("updatesItself", true); set => prefs.Set("updatesItself", value); }

    private void Be(UpdateState now) { State = now; Changed?.Invoke(); }

    public async Task Tick(Func<bool> idle)
    {
        if (State is UpdateState.Getting or UpdateState.Checking) return;
        if (DateTime.UtcNow - asked > TimeSpan.FromHours(12)) await Check();
        if (Itself && State is UpdateState.Found f && !(prefs.Text("updateTried") == f.Release.Version && DateTimeOffset.UtcNow.ToUnixTimeSeconds() - prefs.Number("updateTriedAt", 0) is >= 0 and < 86_400) && idle()) await Install(idle);
    }

    public async Task Check()
    {
        if (State is UpdateState.Getting or UpdateState.Checking) return;
        asked = DateTime.UtcNow;
        Be(new UpdateState.Checking());
        try
        {
            using var patience = new CancellationTokenSource(TimeSpan.FromSeconds(30));
            using var reply = await web.GetAsync("https://api.github.com/repos/Maestro2903/eevee/releases/latest", patience.Token);
            if (!reply.IsSuccessStatusCode || Json.Read(await reply.Content.ReadAsStringAsync(patience.Token)) is not { } d) { Be(new UpdateState.Failed("GitHub couldn’t be reached. Eevee tries again later.")); return; }
            if (!Release.Newer(d.Text("tag_name").TrimStart('v'), version)) { Be(new UpdateState.Newest()); return; }
            Be(Release.Of(d, kind) is { } release ? new UpdateState.Found(release) : new UpdateState.Failed("The newest release isn’t complete yet. Eevee tries again later."));
        }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException or IOException) { Be(new UpdateState.Failed("GitHub couldn’t be reached. Eevee tries again later.")); }
    }

    public TimeSpan Stalls { get; init; } = TimeSpan.FromSeconds(90);

    private async Task Copy(HttpResponseMessage reply, Stream to, long most, CancellationTokenSource patience)
    {
        var (room, sum) = (new byte[1 << 17], 0L);
        await using var from = await reply.Content.ReadAsStreamAsync(patience.Token);
        for (var size = reply.Content.Headers.ContentLength ?? 0; ;)
        {
            patience.CancelAfter(Stalls);
            var n = size > most ? 0 : await from.ReadAsync(room, patience.Token);
            if (size > most || (sum += n) > most) throw new SignInProblem("The update is too big, so it wasn’t used.");
            if (n == 0) return;
            await to.WriteAsync(room.AsMemory(0, n), patience.Token);
        }
    }

    public async Task Install(Func<bool>? still = null)
    {
        if (State is not UpdateState.Found { Release: { } release }) return;
        Be(new UpdateState.Getting(release.Version));
        var file = Path.Combine(folder, $"Eevee-{release.Version}-{Guid.NewGuid():N}.exe");
        try
        {
            if (Directory.Exists(folder)) Directory.Delete(folder, true);
            Directory.CreateDirectory(folder);
            using var small = new MemoryStream();
            if (room(folder) < Needs) throw new SignInProblem("The update needs 1.6 GB of free space on this PC.");
            using var patience = new CancellationTokenSource(Stalls);
            using (var signed = await web.GetAsync(release.Signature, HttpCompletionOption.ResponseHeadersRead, patience.Token))
            {
                signed.EnsureSuccessStatusCode();
                await Copy(signed, small, 10_000, patience);
            }
            var signature = Encoding.ASCII.GetString(small.ToArray());
            if (!Release.Made(release.Version, release.Sha, signature, maker ?? Release.Key)) throw new SignInProblem("The update isn’t signed by the people who made this copy, so it wasn’t used.");
            using (var reply = await web.GetAsync(release.Installer, HttpCompletionOption.ResponseHeadersRead, patience.Token))
            {
                reply.EnsureSuccessStatusCode();
                await using var to = new FileStream(file, FileMode.CreateNew, FileAccess.Write, FileShare.None);
                await Copy(reply, to, Most, patience);
            }
            string sha;
            await using (var read = File.OpenRead(file)) sha = Convert.ToHexStringLower(await SHA256.HashDataAsync(read));
            if (sha != release.Sha) throw new SignInProblem("The update was damaged on the way, so it wasn’t used.");
            if (still?.Invoke() == false) { File.Delete(file); Be(new UpdateState.Found(release)); return; }
            prefs.Set("updateTried", release.Version);
            prefs.Set("updateTriedAt", (double)DateTimeOffset.UtcNow.ToUnixTimeSeconds());
            run(file);
        }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException or IOException or UnauthorizedAccessException or SignInProblem or System.ComponentModel.Win32Exception)
        {
            Be(new UpdateState.Failed(e is SignInProblem ? e.Message : "The update couldn’t be downloaded. Eevee tries again later."));
        }
    }
}
