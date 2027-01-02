using System.Diagnostics;
using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;

namespace Eevee;

internal sealed class Dictating
{
    private enum State { Off, Hearing, Writing }
    private readonly Assistant it;
    private readonly Prefs prefs;
    private readonly Ear ear;
    private readonly Tray tray;
    private readonly Hold hold = new();
    private readonly DispatcherTimer released = new() { Interval = TimeSpan.FromMilliseconds(15) };
    private readonly DispatcherTimer limit = new() { Interval = TimeSpan.FromMinutes(10) };
    private readonly TextBlock said = Look.Text("", "Body", 2);
    private readonly Bars bars;
    private readonly ProgressRing ring = new() { Width = 18, Height = 18 };
    private State state;
    private Scribe? scribe;
    private Task? opening;
    private Bubble? pill;
    private uint key;
    private int notes;
    private (string Id, TaskCompletionSource<string?> Answer)? tidying;

    public Dictating(Assistant it, Prefs prefs, Ear ear, Tray tray)
    {
        (this.it, this.prefs, this.ear, this.tray) = (it, prefs, ear, tray);
        bars = new Bars(() => it.Loud);
        released.Tick += (_, _) => { if (Typing.GetAsyncKeyState((int)key) < 0) return; released.Stop(); Act(hold.Up(Now)); };
        limit.Tick += (_, _) => _ = Finish();
        it.DictationLost += why => Broke(why);
        it.Others += e =>
        {
            if (e.Text("type") == "touched_up" && tidying is { } t && t.Id == e.Text("id")) t.Answer.TrySetResult(e.Text("text") is { Length: > 0 } text ? text : null);
        };
    }

    private static double Now => Stopwatch.GetTimestamp() / (double)Stopwatch.Frequency;
    public string Last { get; private set; } = "";
    public bool On => state != State.Off;
    public bool Tidies { get => prefs.Yes("dictationTidies"); set => prefs.Set("dictationTidies", value); }

    public void Shortcut()
    {
        var wanted = prefs.Text("dictationKeys", Tray.Writing[0].Name);
        if (wanted.Length == 0) { tray.NoKey(2); return; }
        if (tray.Key(2, Tray.Writing, wanted, Pressed) is not { } got) return;
        key = got.Key;
        if (got.Name != wanted && prefs.Has("dictationKeys")) it.Report($"Another app uses {wanted}, so it’s {got.Name} now.");
        Keys = got.Name;
    }

    public string Keys { get; private set; } = "";

    public void Pressed() { Act(hold.Down(Now)); if (hold.On && !hold.Locked) released.Start(); }

    private void Act(Hold.Act what)
    {
        if (what == Hold.Act.Start) { if (state == State.Off) _ = Begin(); else hold.End(); }
        else if (what == Hold.Act.Finish && state == State.Hearing) _ = Finish();
    }

    private async Task Begin()
    {
        if (!ear.Here) { hold.End(); Note("This copy of Eevee came without its ear. Download it again."); return; }
        var mine = new Scribe();
        (state, scribe) = (State.Hearing, mine);
        mine.Words += now => pill?.DispatcherQueue.TryEnqueue(() => { if (scribe == mine && state == State.Hearing) said.Text = Tail(now); });
        Draw("Listening");
        tray.Key(3, 0, 0x1B, Cancel);
        limit.Start();
        opening = Ready(mine);
        try
        {
            var focus = await Typing.Here();
            if (scribe != mine || state != State.Hearing) return;
            if (focus.Secret) { Cancel(); Note("That’s a password box, so Eevee stays out of it."); return; }
            await it.Dictate(mine.Hear);
            if (state != State.Hearing) { it.Undictate(); return; }
            if (scribe != mine) return;
            await opening;
        }
        catch (Exception e) when (e is IOException or InvalidOperationException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException or DllNotFoundException) { if (scribe == mine) Broke(e is IOException ? e.Message : "Your PC couldn’t get ready to hear you."); }
    }

    private async Task Ready(Scribe mine) => mine.Begin(await ear.Model());

    private static string Tail(string text) => text.Length <= 90 ? text : "…" + text[(text.IndexOf(' ', text.Length - 88) is > 0 and var i ? i : text.Length - 88)..];

    private async Task Finish()
    {
        if (state != State.Hearing || scribe is not { } mine) return;
        state = State.Writing;
        var into = Typing.GetForegroundWindow();
        hold.End();
        await Task.Delay(200);
        if (scribe != mine) return;
        Still();
        Draw("Writing");
        try { if (opening is { } o) await o; } catch (Exception e) when (e is not OutOfMemoryException) { if (scribe == mine) { End(); Note("Your PC couldn’t get ready to hear you. Try again."); } return; }
        mine.Finish();
        string heard;
        try { heard = await mine.Said; } catch (IOException e) { if (scribe == mine) { End(); Note(e.Message); } return; }
        if (scribe != mine) return;
        var text = Tidy.Light(heard, [.. it.Vocabulary.Select(w => (w.Heard, w.Meant))], Spelling.Knows);
        if (Tidies && text.Split(' ').Length > 3 && await Tidied(text) is { } better) text = better;
        if (scribe != mine) return;
        if (text.Length == 0) { End(); return; }
        Last = text;
        var why = await Write(text, into);
        if (scribe != mine) return;
        End();
        if (why is not null) Note(why);
    }

    private async Task<string?> Write(string text, nint into)
    {
        await Typing.LetGo();
        var focus = await Typing.Here();
        async Task<string> Copied(string why) { await Clip.Put(text); return why; }
        if (focus.Window == 0 || Eyes.Mine.Contains(focus.Window) && !App.InFront) return await Copied("What you said is copied. Paste it with Ctrl + V.");
        if (focus.Secret) return await Copied("That’s a password box, so what you said is only copied.");
        if (focus.Window != into) return await Copied("You changed apps, so what you said is copied. Paste it with Ctrl + V.");
        if (focus.Id != Environment.ProcessId && Hands.Raised(focus.Id)) return await Copied($"{focus.Name} runs as an administrator, so Windows keeps Eevee out. What you said is copied.");
        var fitted = Tidy.Fitted(text, focus.Before, Tidy.RunsLines(focus.Process));
        if (!fitted.Contains('\n')) return await Typing.Write(fitted, focus.Window) ? null : await Copied("You changed apps, so what you said is copied. Paste it with Ctrl + V.");
        return await Clip.Paste(fitted, () => Typing.GetForegroundWindow() == focus.Window && Typing.Ctrl('V')) == Clip.End.Left ? $"{focus.Name} didn’t take it, so what you said is copied. Paste it with Ctrl + V." : null;
    }

    private async Task<string?> Tidied(string text)
    {
        if (it.Setup != Setup.Ready || it.KeysAway) return null;
        var (id, answer) = ("dictated-" + Guid.NewGuid().ToString("N"), new TaskCompletionSource<string?>());
        tidying = (id, answer);
        it.Signal("touch_up", new JsonObject { ["id"] = id, ["text"] = text, ["way"] = "dictated", ["ask"] = "" });
        var done = await Task.WhenAny(answer.Task, Task.Delay(6000)) == answer.Task ? await answer.Task : null;
        tidying = null;
        return done;
    }

    public void CopyLast() { if (Last.Length > 0) _ = Clip.Put(Last); }

    private void Still() { limit.Stop(); released.Stop(); it.Undictate(); hold.End(); }

    public void Cancel()
    {
        if (!On) return;
        var old = scribe;
        Still();
        End();
        old?.Drop();
    }

    private void Broke(string why)
    {
        if (state != State.Hearing) return;
        var had = said.Text is "Listening" ? "" : said.Text;
        Cancel();
        if (had.Length > 0) Last = had;
        Note(had.Length == 0 ? "Eevee couldn’t hear you. " + why : "Listening stopped. What you said so far is in the menu of Eevee’s icon by the clock.");
    }

    private void End()
    {
        (state, scribe, opening) = (State.Off, null, null);
        tray.NoKey(3);
        tidying?.Answer.TrySetResult(null);
        pill?.Close();
        pill = null;
    }

    private void Draw(string text)
    {
        said.Text = text;
        said.VerticalAlignment = VerticalAlignment.Center;
        var inside = Look.Spread(12, (state == State.Writing ? Look.Detached(ring) : Look.Detached(bars), false), (Look.Detached(said), true));
        inside.Padding = new Thickness(18, 12, 18, 12);
        var old = pill;
        pill = new Bubble("Eevee dictation", inside, 440, false, MainWindow.Wanted(prefs));
        pill.Appear();
        old?.Close();
        Announce(text);
    }

    private void Announce(string text) => FrameworkElementAutomationPeer.CreatePeerForElement(said)?.RaiseNotificationEvent(AutomationNotificationKind.ActionCompleted, AutomationNotificationProcessing.ImportantMostRecent, text, "dictation");

    public async void Note(string why)
    {
        if (On) { Announce(why); return; }
        var mine = ++notes;
        Look.Detached(said);
        pill?.Close();
        said.Text = why;
        var inside = Look.Stack(0, Look.Detached(said));
        inside.Padding = new Thickness(18, 12, 18, 12);
        var shown = pill = new Bubble("Eevee", inside, 440, false, MainWindow.Wanted(prefs));
        shown.Appear();
        Announce(why);
        await Task.Delay(TimeSpan.FromSeconds(Math.Max(4, why.Length / 14.0)));
        if (mine != notes || pill != shown) return;
        shown.Close();
        pill = null;
    }

    public void Quit() { Cancel(); pill?.Close(); pill = null; }
    public void Pose(string words) { state = State.Hearing; Draw("Listening"); said.Text = words; }
    public void Unpose() => End();
}
