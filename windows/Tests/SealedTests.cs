using System.Runtime.CompilerServices;
using System.Text.RegularExpressions;
using Xunit;

namespace Eevee.Tests;

public class SealedTests
{
    private static string There([CallerFilePath] string here = "") => Path.Combine(Path.GetDirectoryName(here)!, "..", "..", "android", "app", "src", "main", "java", "com", "eevee", "android", "ui", "Sealed.kt");
    private static string Flat(string s) => Regex.Replace(s, @"\s+", "");

    [Fact]
    public void ItIsSealedAsOnAndroid()
    {
        var kotlin = File.ReadAllText(There());
        Assert.Contains($"const val RULES = \"{SealedPage.Rules}\"", kotlin);
        var theirs = Flat(Regex.Match(kotlin, "val bridge = \"\"\"(.*?)\"\"\"", RegexOptions.Singleline).Groups[1].Value.Replace("${'$'}", "$").Replace("const port = window.card,", "const port = window.chrome?.webview,"));
        var ours = Flat(Regex.Replace(SealedPage.Bridge, @"[ ]*addEventListener\(""wheel"".*\n", ""));
        Assert.True(theirs.Length > 2000 && ours == theirs);
        Assert.Equal(Flat(Regex.Match(kotlin, "val look = \"\"\"(.*?)\"\"\"", RegexOptions.Singleline).Groups[1].Value), Flat(SealedPage.Look));
    }

    [Theory]
    [InlineData("<LINK/rel=x><p>a</p></iframe >", "<x-LINK/rel=x><p>a</p></x-iframe >")]
    [InlineData("<svg:link><linked><meta", "<x-link><linked><x-meta")]
    [InlineData("<base>", "<x-base>")]
    public void WhatLoadsIsRenamed(string html, string clean) => Assert.Equal(clean, SealedPage.Clean(html));

    [Fact]
    public void OnlyAVideosCodeIsPlayed()
    {
        Assert.True(SealedPage.IsVideo("dQw4w9WgXcQ") && SealedPage.IsVideo("a-_45678901"));
        foreach (var odd in new[] { "", "short", "dQw4w9WgXcQ\n", "dQw4w9WgXc\"", "dQw4w9WgXcQ?x" }) Assert.False(SealedPage.IsVideo(odd));
    }
}
