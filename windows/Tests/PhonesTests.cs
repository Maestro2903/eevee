using System.Net;
using Xunit;

namespace Eevee.Tests;

public class PhonesTests
{
    private sealed class Cloud : HttpMessageHandler
    {
        public bool Refuses { get; set; }
        public int Link { get; set; } = 426;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage r, CancellationToken until)
        {
            var path = r.RequestUri!.AbsolutePath;
            var (status, said) = r.RequestUri.Host.EndsWith("workers.dev") ? (Link, "{}")
                : Refuses ? (400, """{"success":false,"errors":[{"code":1000,"message":"Invalid API Token"}]}""")
                : (200, $$"""{"success":true,"result":{{(path.EndsWith("/accounts") ? """[{"id":"a1","name":"Mine"}]""" : path.EndsWith("/scripts") ? "[]" : path.EndsWith("/subdomain") ? """{"subdomain":"made-up"}""" : "{}")}}}""");
            return Task.FromResult(new HttpResponseMessage((HttpStatusCode)status) { Content = new StringContent(said) });
        }
    }

    private static async Task<(Assistant It, Still Brain, Memory Safe, Cloud Cloud, List<string> Asked)> Ready(bool yes = true)
    {
        var (safe, brain, prefs, cloud, asked) = (new Memory(), new Still(), new Prefs(), new Cloud(), new List<string>());
        safe.Write("claude", "sk-ant-" + new string('a', 40));
        var file = Path.Combine(Directory.CreateTempSubdirectory("eevee").FullName, "cloud.json");
        var it = new Assistant(brain, new KeyRing(safe, prefs, new Pretend(_ => (503, ""))), prefs, (_, _) => { });
        it.Use(safe, t => new RelaySetup(t, file, () => [1], cloud, TimeSpan.FromMilliseconds(1)), why => { asked.Add(why); return Task.FromResult(yes); });
        await it.Launch();
        return (it, brain, safe, cloud, asked);
    }

    private static readonly string Token = "cfut_" + new string('x', 40);

    [Fact]
    public async Task OneTokenPutsTheRelayThereAndShowsTheCode()
    {
        var (it, brain, safe, _, asked) = await Ready();
        Assert.Equal(1, brain.Started);
        it.TakeToken("sk-ant-" + new string('a', 40));
        Assert.Contains("Claude", Assert.IsType<RelayState.Failed>(it.Relay).Why);
        it.TakeToken(Token);
        await CoreTests.Until(() => it.Relay is RelayState.Ready && brain.Started == 2, 5);
        Assert.True(brain.Last("phone_pair") is null && asked.Count == 0, "no code shows unasked");
        await it.AddPhone();
        Assert.True(brain.Last("phone_pair")!.Yes("alone") && asked is [var why] && why.Contains("also while this PC is off"));
        Assert.True(it.KeepsToken && safe.Read("cloudflare") == Token && brain.Started == 2);
        brain.Say("""{"type":"phone_code","code":"eevee-abc"}""");
        Assert.Equal("eevee-abc", it.PhoneCode);
        brain.Say("""{"type":"phones","ready":true,"connected":true,"saved":"[{\"id\":\"p\"}]","items":[{"id":"p","name":"Pixel","kind":"android","on":true,"files":true}]}""");
        Assert.True(it.PhoneCode == "" && safe.Read("phones") == """[{"id":"p"}]""" && it.Phones.Items is [{ Android: true, Files: true, Shell: false }]);
        it.ForgetToken();
        Assert.True(!it.HasToken && safe.Read("cloudflare") == "");
    }

    [Fact]
    public async Task ARightIsGivenOnlyAfterWindowsHello()
    {
        var (it, brain, _, _, asked) = await Ready(false);
        await it.AddPhone();
        Assert.Null(brain.Last("phone_pair"));
        asked.Clear();
        brain.Say("""{"type":"phones","ready":true,"items":[{"id":"p","name":"Pixel"}]}""");
        await it.Give(it.Phones.Items[0], "shell", true);
        Assert.True(brain.Last("phone_give") is null && asked is ["Let Pixel run commands on this PC"]);
        await it.Give(it.Phones.Items[0], "shell", false);
        Assert.False(brain.Last("phone_give")!.Yes("on"));
        var (other, its, _, _, _) = await Ready();
        its.Say("""{"type":"phones","ready":true,"items":[{"id":"p","name":"Pixel"}]}""");
        await other.Give(other.Phones.Items[0], "files", true);
        Assert.True(its.Last("phone_give")!.Yes("on") && its.Last("phone_give")!.Text("what") == "files");
        its.Say("""{"type":"phones","ready":true,"items":[{"id":"p","name":"Pixel","shell":true,"open":true}]}""");
        Assert.Contains("opened a terminal", other.Notice);
    }

    [Fact]
    public async Task ADeadTokenIsForgottenAndABadLineIsNot()
    {
        var (it, _, safe, cloud, _) = await Ready();
        it.TakeToken(Token);
        await CoreTests.Until(() => it.Relay is RelayState.Ready, 5);
        cloud.Link = 0 + 503;
        await it.Renew();
        Assert.True(it.Relay is RelayState.Failed && it.HasToken);
        cloud.Link = 401;
        await it.Renew();
        Assert.Contains("Another computer", Assert.IsType<RelayState.Failed>(it.Relay).Why);
        (cloud.Link, cloud.Refuses) = (426, true);
        await it.Renew();
        Assert.True(!it.HasToken && safe.Read("cloudflare") == "");
    }

    [Fact]
    public async Task TheLocksAreMadeOnceAndKept()
    {
        var (_, brain, safe, _, _) = await Ready();
        var (chats, logins) = (safe.Read("chats"), safe.Read("logins"));
        Assert.True(chats.Length == 43 && logins.Length == 43 && chats != logins);
        brain.Say("""{"type":"login_lock_wanted","id":"1","lock":"short"}""");
        await CoreTests.Until(() => brain.Last("answer")?.Text("id") == "1", 5);
        Assert.True(brain.Last("answer")!.Text("lock") == "" && safe.Read("logins") == logins);
        brain.Say($$"""{"type":"login_lock_wanted","id":"2","lock":"{{chats}}"}""");
        await CoreTests.Until(() => brain.Last("answer")?.Text("id") == "2", 5);
        Assert.Equal(chats, safe.Read("logins"));
        brain.Say("""{"type":"chat_lock_wanted","id":"3"}""");
        await CoreTests.Until(() => brain.Last("answer")?.Text("id") == "3", 5);
        Assert.True(safe.Read("chats") != chats && brain.Last("answer")!.Text("lock") == safe.Read("chats"));
    }
}
