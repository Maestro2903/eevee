using Xunit;

namespace Eevee.Tests;

public class ListsTests
{
    private static async Task<(Assistant It, Still Brain, Memory Safe)> Ready()
    {
        var (safe, brain, prefs) = (new Memory(), new Still(), new Prefs());
        safe.Write("claude", "sk-ant-" + new string('a', 40));
        var it = new Assistant(brain, new KeyRing(safe, prefs, new Pretend(_ => (503, ""))), prefs, (_, _) => { });
        it.Use(safe, t => new RelaySetup(t, "none", () => null), _ => Task.FromResult(true));
        await it.Launch();
        return (it, brain, safe);
    }

    [Fact]
    public async Task MailIsConnectedReadAndSent()
    {
        var (it, brain, safe) = await Ready();
        it.ConnectMail("me", "x");
        Assert.True(it.MailProblem is not null && brain.Last("mail_connect") is null);
        it.ConnectMail("me@mail.example", "abcd efgh");
        brain.Say("""{"type":"mail","connected":false,"address":"","problem":"Gmail didn't take that password."}""");
        Assert.True(!it.HasMail && !it.MailBusy && it.MailProblem!.Contains("password") && safe.Read("mail") == "");
        brain.Say("""{"type":"mail","connected":true,"address":"me@mail.example","password":"abcdefgh"}""");
        Assert.True(it.HasMail && safe.Read("mail") == "abcdefgh");
        it.LoadMail(" invoices ");
        brain.Say("""{"type":"mail_list","query":"","items":[{"id":"old"}]}""");
        Assert.True(it.Mail.Loading && it.Mail.Items.Count == 0);
        brain.Say("""{"type":"mail_list","query":"invoices","items":[{"id":"1","from":"Meera","address":"meera@example.com","subject":"Lunch","date":"2027-01-02T10:00:00+05:30","unread":true},{"subject":"no id"}]}""");
        var letter = Assert.Single(it.Mail.Items);
        Assert.True(letter.Unread && letter.ReplyTo == "meera@example.com" && letter.Date == new DateTimeOffset(2027, 1, 2, 10, 0, 0, TimeSpan.FromHours(5.5)));
        it.Read(letter);
        brain.Say("""{"type":"mail_letter","letter":{"id":"other","text":"no"}}""");
        Assert.True(it.Opening);
        brain.Say("""{"type":"mail_letter","letter":{"id":"1","from":"Meera","subject":"Lunch","text":"Friday?"}}""");
        Assert.True(!it.Opening && it.Opened!.Text == "Friday?" && !it.Mail.Items[0].Unread);
        it.Write(Draft.Answer(letter));
        Assert.Equal(("meera@example.com", "Re: Lunch", "1"), (it.Writes!.To, it.Writes.Subject, it.Writes.Answers));
        it.SendMail(it.Writes);
        Assert.Null(brain.Last("mail_send"));
        it.SendMail(it.Writes with { Body = "Yes" });
        Assert.Equal("1", brain.Last("mail_send")!.Text("reply_to"));
        brain.Say("""{"type":"mail_sent","ok":false,"note":"No line."}""");
        Assert.True(it.Writes is { Sending: false, Body: "Yes", Problem: "No line." });
        brain.Say("""{"type":"mail_sent","ok":true}""");
        Assert.True(it.Writes is null && it.Notice == "Sent.");
    }

    [Fact]
    public async Task ARoutineIsReadSentAndDrafted()
    {
        var (it, brain, _) = await Ready();
        brain.Say("""{"type":"routines","items":[{"id":"r","name":"Morning","what":"Say hi","when":{"kind":"days","days":[0,1,2,3,4],"at":"07:30"},"said":"Weekdays at 7:30","next":1798855200,"runs":[{"at":1798768800.25,"how":"done","line":"Two meetings.","seen":false},{"at":1,"how":"odd"}]},{"id":"bad"}]}""");
        var r = Assert.Single(it.Routines);
        Assert.True(r is { Kind: "weekdays", Hour: 7, Minute: 30, On: true, Aloud: true, Unread: true } && r.Runs.Count == 1);
        Assert.Equal("""{"id":"r","name":"Morning","what":"Say hi","when":{"at":"07:30","kind":"days","days":[0,1,2,3,4]},"on":true,"aloud":true}""", r.Sent().ToJsonString());
        foreach (var (kind, want) in new[] { ("month", "\"kind\":\"month\",\"day\":1"), ("hours", "\"kind\":\"hours\",\"every\":3"), ("once", "\"kind\":\"once\",\"date\":\"2027-02-01\""), ("weekends", "\"days\":[5,6]") }) Assert.Contains(want, (r with { Kind = kind, Once = "2027-02-01" }).Sent().ToJsonString());
        it.TalkAbout(r, r.Runs[0]);
        Assert.Equal(1798768800.25, brain.Last("routine_talk")!.Number("at"));
        it.DraftRoutine("every friday");
        brain.Say("""{"type":"routine_drafted","n":0,"routine":{"name":"Late","when":{"kind":"days","days":[1],"at":"08:00"}}}""");
        Assert.True(it.Drafting);
        brain.Say("""{"type":"routine_drafted","n":1,"routine":{"name":"Week","what":"Sum up","when":{"kind":"days","days":[4],"at":"17:00"}}}""");
        Assert.True(!it.Drafting && it.Editing is { Name: "Week", Kind: "chosen" });
        it.Save(it.Editing!);
        var n = brain.Last("routine_save")!.Text("n");
        brain.Say("""{"type":"routines","items":[],"unsaved":"another","problem":"no"}""");
        Assert.True(it.Editing is not null && it.RoutineProblem is null);
        brain.Say($$"""{"type":"routines","items":[],"saved":"{{n}}"}""");
        Assert.Null(it.Editing);
        Assert.False(Routine.New(what: "x", kind: "chosen", days: []).Ready);
        Assert.All(Routine.Ideas, i => Assert.True(i.Ready));
    }

    [Fact]
    public async Task SpotifyIsConnectedWithAnIdOfYourOwn()
    {
        var (it, brain, _) = await Ready();
        var asked = 0;
        it.AsksSpotify = () => asked++;
        it.ConnectSpotify();
        Assert.True(it.SpotifyOpen && asked == 1 && brain.Last("spotify_connect") is null);
        it.ConnectSpotify("https://developer.spotify.com");
        Assert.True(it.SpotifyProblem is not null && brain.Last("spotify_connect") is null);
        var id = new string('a', 30) + "07";
        it.ConnectSpotify($" {id}\n");
        Assert.True(it.SpotifyProblem is null && brain.Last("spotify_connect")!.Text("client") == id);
        brain.Say("""{"type":"spotify","connected":true,"token":"made-up"}""");
        Assert.True(it.HasSpotify && !it.SpotifyOpen);
        await it.Launch();
        brain.Say("""{"type":"spotify","connected":false,"token":""}""");
        it.ConnectSpotify();
        Assert.True(asked == 1 && it.SpotifyOpen && it.SpotifyId == id, "a wrong id can be changed");
    }

    [Fact]
    public async Task MusicFollowsWhatPlays()
    {
        var (it, brain, safe) = await Ready();
        brain.Say("""{"type":"spotify","connected":true,"token":"made-up"}""");
        Assert.True(it.HasSpotify && safe.Read("spotify") == "made-up" && brain.Last("music")!.Text("action") == "refresh");
        var at = new DateTime(2027, 1, 2, 10, 0, 0, DateTimeKind.Utc);
        it.Now = () => at;
        brain.Say("""{"type":"now_playing","track":{"title":"Midnight City","artist":"M83","playing":true,"position":30,"duration":200}}""");
        Assert.Equal((37, 200, "0:37", "1:02:05"), (it.Track!.Where(at.AddSeconds(7)), it.Track.Where(at.AddHours(1)), Track.Clock(37.9), Track.Clock(3725)));
        brain.Say("""{"type":"now_playing","track":null}""");
        Assert.Null(it.Track);
        it.FindSongs("m83");
        brain.Say("""{"type":"music_found","query":"","items":[{"uri":"spotify:playlist:1","title":"Mine"}]}""");
        brain.Say("""{"type":"music_found","query":"older","kind":"track","items":[]}""");
        Assert.True(it.Seeking && it.Playlists.Count == 1);
        brain.Say("""{"type":"music_found","query":"m83","kind":"track","items":[{"uri":"spotify:track:1","title":"Wait","by":"M83"}]}""");
        Assert.True(!it.Seeking && it.Songs is [{ By: "M83" }]);
        brain.Say("""{"type":"spotify","connected":false,"token":""}""");
        Assert.True(!it.HasSpotify && safe.Read("spotify") == "" && it.Songs.Count == 0);
    }
}
