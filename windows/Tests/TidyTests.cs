using System.Diagnostics;
using Xunit;

namespace Eevee.Tests;

public class TidyTests
{
    [Fact]
    public void HoldingAndTapping()
    {
        var hold = new Hold();
        Assert.Equal((Hold.Act.Start, Hold.Act.None, Hold.Act.Finish), (hold.Down(0), hold.Down(0.1), hold.Up(2)));
        Assert.Equal((Hold.Act.Start, Hold.Act.None, Hold.Act.Finish, Hold.Act.None), (hold.Down(10), hold.Up(10.1), hold.Down(20), hold.Up(20.1)));
        hold.Down(30);
        hold.End();
        Assert.Equal((Hold.Act.None, Hold.Act.Start), (hold.Up(31), hold.Down(32)));
    }

    [Theory]
    [InlineData("Um, so I was thinking, uh, maybe Monday.", "So I was thinking, maybe Monday.")]
    [InlineData("I I I think so", "I think so")]
    [InlineData("It had had an effect", "It had had an effect")]
    [InlineData("The umbrella is in the hum of the city", "The umbrella is in the hum of the city")]
    [InlineData("uh", "")]
    [InlineData("", "")]
    [InlineData("no no no", "no")]
    [InlineData("Hmm. Let’s go", "Let’s go")]
    [InlineData("Bye bye", "Bye bye")]
    [InlineData("The drum, um, kit", "The drum, kit")]
    [InlineData("Ahmed said ah yes", "Ahmed said yes")]
    [InlineData("He’s um-hmm happy", "He’s um-hmm happy")]
    public void FillersGoAndRealWordsStay(string said, string tidy) => Assert.Equal(tidy, Tidy.Light(said));

    [Fact]
    public void NamesItWasTaughtAreWrittenRight()
    {
        (string, string)[] known = [("cooper netties", "Kubernetes"), ("", "Indiranagar")];
        string[] words = ["station", "indiana", "meet", "installs"];
        string Said(string s) => Tidy.Light(s, known, w => words.Contains(w.ToLowerInvariant()));
        Assert.Equal("Meet at Indiranagar station", Said("Meet at Indirenager station"));
        Assert.Equal("It installs Kubernetes", Said("It installs cooper netties"));
        Assert.Equal("Indiana", Said("Indiana"));
        Assert.Equal("indiranagar", Said("indiranagar"));
        Assert.Equal("$1 \\0", Tidy.Light("pay", [("pay", "$1 \\0")]));
        Assert.Equal((3, 3, 0), (Tidy.Apart("kitten", "sitting"), Tidy.Apart("", "abc"), Tidy.Apart("same", "same")));
    }

    [Fact]
    public void LongTextIsTidiedAtOnce()
    {
        var clock = Stopwatch.StartNew();
        Tidy.Light(string.Concat(Enumerable.Repeat("um I I I went to the shop, uh, and ", 4000)), [("shop", "market"), ("", "Indiranagar")], _ => false);
        Assert.True(clock.Elapsed.TotalSeconds < 5);
    }

    [Fact]
    public void ItFitsWhereTheCursorIs()
    {
        Assert.Equal((" hello", " hello"), (Tidy.Fitted("hello", 'd', false), Tidy.Fitted("hello", '.', false)));
        foreach (var before in new char?[] { null, ' ', '\n', '(', '“', '@' }) Assert.Equal("hello", Tidy.Fitted("hello", before, false));
        Assert.Equal((", too", "ls rm x"), (Tidy.Fitted(", too", 'd', false), Tidy.Fitted("ls\nrm\r\nx", null, true)));
        Assert.True(Tidy.RunsLines("WindowsTerminal") && Tidy.RunsLines("cmd") && !Tidy.RunsLines("slack"));
    }
}
