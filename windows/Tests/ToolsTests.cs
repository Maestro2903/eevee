using System.Text.Json.Nodes;
using Xunit;

namespace Eevee.Tests;

public class ToolsTests
{
    private static async Task<(Assistant It, Still Brain, Memory Safe)> Ready(Memory? safe = null)
    {
        var (brain, prefs) = (new Still(), new Prefs());
        safe ??= new Memory();
        safe.Write("claude", "sk-ant-" + new string('a', 40));
        var it = new Assistant(brain, new KeyRing(safe, prefs, new Pretend(_ => (503, ""))), prefs, (_, _) => { });
        it.Use(safe, t => new RelaySetup(t, "none", () => null), _ => Task.FromResult(true));
        await it.Launch();
        return (it, brain, safe);
    }

    [Fact]
    public void AConnectorIsReadFromAnythingPasted()
    {
        Assert.Equal(("Notion", "https://mcp.notion.com/mcp"), (Plug.Read("https://mcp.notion.com/mcp")[0].Name, Plug.Read("https://mcp.notion.com/mcp")[0].Url));
        var run = Plug.Read("API_KEY=secret-one uvx 'my tool' mcp-server-notes@latest")[0];
        Assert.Equal(("My Tool", "uvx", "my tool|mcp-server-notes@latest"), (run.Name, run.Command, string.Join("|", run.Args)));
        Assert.Equal(["API_KEY=(hidden)"], run.Sets);
        var two = Plug.Read("""{"mcpServers":{"b-server":{"url":"https://b.example/mcp","headers":{"Authorization":"Bearer abc","X-Team":"1"}},"a":{"command":"C:\\Tools\\thing.exe","args":["--port",5,true],"env":{"HOME":"C:\\Users\\me"}}}}""");
        Assert.Equal(["A", "B"], two.Select(p => p.Name));
        Assert.Equal(("--port 5 true", "abc", "1"), (string.Join(" ", two[0].Args), two[1].Token, two[1].Headers["X-Team"]));
        Assert.Equal(["HOME=C:\\Users\\me"], two[0].Sets);
        Assert.Equal("Thing", Plug.Read("""{"command":"C:\\Tools\\thing.exe"}""")[0].Name);
        Assert.Equal("Files", Plug.Read("\"files\": {\"command\":\"npx\"}")[0].Name);
        foreach (var bad in new[] { "", "http://example.com/mcp", "https://me:pw@example.com", "https://a.example/x y", "{\"a\":", "{\"a\":{\"command\":\"x\",\"args\":{}}}", "{}" }) Assert.Throws<SignInProblem>(() => Plug.Read(bad));
        Assert.Equal("http://homeassistant.local:8123/api/mcp", Plug.Home("homeassistant.local:8123/lovelace", new string('t', 30)).Url);
        Assert.Throws<SignInProblem>(() => Plug.Home("http://example.com", new string('t', 30)));
    }

    [Fact]
    public async Task AConnectorIsKeptTurnedAndItsSecretsStay()
    {
        var (it, brain, safe) = await Ready();
        it.AddPlugs([Plug.At("Notion", "https://mcp.notion.com/mcp")]);
        it.AddPlugs([Plug.At("notion", "https://mcp.notion.com/mcp", "token")]);
        Assert.Equal(["Notion", "notion 2"], it.Plugs.Select(p => p.Name));
        var one = it.Plugs[0];
        Assert.Equal(one.Id, brain.Last("plug_sign_in")!.Text("id"));
        brain.Say($$"""{"type":"plugs","items":[{"id":"{{one.Id}}","state":"on","tools":[{"name":"find","reads":true},{"name":"make","title":"Make a page","mark":"m1"}]},{"id":"other","state":"on"}]}""");
        Assert.Equal("Works, with 2 tools", it.Says(one));
        it.Allow(one, it.StateOf(one)!.Tools[1], true);
        it.Allow(one, it.StateOf(one)!.Tools[0], true);
        Assert.Equal(["m1"], it.Plugs[0].Allowed);
        brain.Say($$"""{"type":"plug_secret","id":"{{one.Id}}","key":"tokens","value":"refresh"}""");
        var (again, second, _) = await Ready(safe);
        Assert.Equal(("refresh", "m1"), (again.Plugs[0].Secrets["tokens"], second.Last("plugs")!.Objects("items")[0].Texts("allowed")[0]));
        again.Turn(again.Plugs[0], false);
        Assert.Equal("Off", again.Says(again.Plugs[0]));
        again.RemovePlug(again.Plugs[0]);
        again.RemovePlug(again.Plugs[0]);
        Assert.Equal("", safe.Read("plugs"));
    }

    [Fact]
    public async Task SkillsWatchesWordsAndWhatsApp()
    {
        var (it, brain, _) = await Ready();
        it.Shape(Skill.Ideas[0]);
        it.Save(it.Shaping!);
        brain.Say("""{"type":"skills","items":[],"problem":"A skill has that name."}""");
        Assert.True(it.Shaping is not null && it.SkillProblem == "A skill has that name.");
        it.Save(it.Shaping!);
        brain.Say("""{"type":"skills","items":[{"id":"1","name":"Weekly report","how":"x"}]}""");
        Assert.True(it.Shaping is null && it.Skills is [{ On: true }]);
        brain.Say("""{"type":"watches","items":[{"id":"w","said":"When Priya emails","on":true,"last":{"line":"She did."}}]}""");
        Assert.Equal("She did.", it.Watches[0].Last);
        brain.Say("""{"type":"vocabulary","items":[{"id":1,"heard":"nachos","meant":"Natchos"},{"heard":"no id","meant":"x"}]}""");
        Assert.Equal("Natchos", Assert.Single(it.Vocabulary).Meant);
        it.ConnectWhatsApp();
        brain.Say("""{"type":"whatsapp","connected":false,"linked":false,"qr":"abc"}""");
        Assert.True(it.WhatsApp is { Code: "abc", Asked: true });
        brain.Say("""{"type":"whatsapp","connected":true,"linked":true,"name":"Me"}""");
        Assert.True(it.WhatsApp is { Connected: true, Asked: false });
        it.News = "who";
        Assert.Equal("who", brain.Last("news")!.Text("how"));
        var (told, played) = ("", 0);
        it.Tells += (_, line) => told = line;
        it.Plays += b => played = b.Length;
        brain.Say("""{"type":"news","line":"A message from Meera.","audio":"AAAA"}""");
        Assert.Equal(("A message from Meera.", 3), (told, played));
        brain.Say("""{"type":"card","id":"reply","kind":"reply","data":{"name":"Meera","moods":["nice"]}}""");
        it.AnswerIn(it.Cards["reply"], "nice");
        Assert.Equal("nice", it.Cards["reply"].Data.Text("writing"));
        brain.Say("""{"type":"reply_failed","id":"reply","problem":"No line."}""");
        Assert.Equal(("", "No line."), (it.Cards["reply"].Data.Text("writing"), it.Cards["reply"].Data.Text("problem")));
    }
}
