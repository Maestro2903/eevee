using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;

namespace Eevee;

internal sealed class Selected
{
    private static readonly (string Id, string Name)[] Ways = [("shorter", "Shorter"), ("clearer", "Clearer"), ("fix", "Fix mistakes"), ("english", "To English"), ("explain", "Explain")];
    private readonly Assistant it;
    private readonly Prefs prefs;
    private readonly Dictating says;
    private readonly Tray tray;
    private readonly StackPanel body = new() { Spacing = 12 };
    private Bubble? panel;
    private Focus? from;
    private string text = "", asking = "", ask = "", way = "";
    private bool grabbing;
    public bool On => panel is not null || grabbing;

    public Selected(Assistant it, Prefs prefs, Dictating says, Tray tray)
    {
        (this.it, this.prefs, this.says, this.tray) = (it, prefs, says, tray);
        it.Others += e =>
        {
            if (e.Text("type") != "touched_up" || panel is null || asking.Length == 0 || e.Text("id") != asking) return;
            asking = "";
            if (e.Has("text")) Done(e.Text("text")); else Failed(e.Text("problem") is { Length: > 0 } why ? why : "That didn’t work. Try again.");
        };
    }

    public void Shortcut()
    {
        var wanted = prefs.Text("selectKeys", Tray.Selecting[0].Name);
        if (wanted.Length == 0) { tray.NoKey(4); return; }
        if (tray.Key(4, Tray.Selecting, wanted, () => _ = Begin()) is { } got && got.Name != wanted && prefs.Has("selectKeys")) it.Report($"Another app uses {wanted}, so it’s {got.Name} now.");
    }

    private async Task Begin()
    {
        if (panel is not null) { Close(); return; }
        if (grabbing) return;
        grabbing = true;
        try
        {
            var focus = await Typing.Here();
            if (focus.Window == 0) return;
            if (focus.Id != Environment.ProcessId && (focus.Process.Length == 0 || HandRules.Blocked(focus.Process, focus.Name))) { says.Note("Eevee doesn’t read from password apps, Windows Settings or terminals."); return; }
            if (focus.Secret) { says.Note("That’s a password box, so Eevee stays out of it."); return; }
            if (focus.Id != Environment.ProcessId && Hands.Raised(focus.Id)) { says.Note($"{focus.Name} runs as an administrator, so Windows keeps Eevee out of it."); return; }
            var found = focus.Selected;
            if (found.Length == 0)
            {
                await Typing.LetGo();
                found = await Clip.Copied(() => Typing.GetForegroundWindow() == focus.Window && Typing.Ctrl('C'));
            }
            if (string.IsNullOrWhiteSpace(found)) { says.Note("Select some text first, then press the shortcut."); return; }
            from = focus;
            Open(found);
        }
        finally { grabbing = false; }
    }

    public void Open(string found)
    {
        (text, asking, ask, way) = (found, "", "", "");
        var top = Look.Spread(8, (Look.Text(found.Trim(), "Quiet", 2), true), (Look.Icon("dismiss", "Close", Close, 12), false));
        var all = Look.Stack(12, top, Look.Detached(body));
        all.Padding = new Thickness(16);
        var esc = new KeyboardAccelerator { Key = Windows.System.VirtualKey.Escape };
        esc.Invoked += (_, e) => { e.Handled = true; Close(); };
        all.KeyboardAccelerators.Add(esc);
        all.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
        var mine = panel = new Bubble("Eevee selected text", all, 420, true, MainWindow.Wanted(prefs));
        mine.Activated += (_, a) => { if (a.WindowActivationState == WindowActivationState.Deactivated && panel == mine && !App.Demo) Close(); };
        Choose();
        mine.Appear();
    }

    private void Put(params UIElement?[] all) { body.Children.Clear(); foreach (var e in all) if (e is not null) body.Children.Add(e); }

    private void Choose()
    {
        var box = new TextBox { PlaceholderText = "Or say what to do", Text = ask, MaxLength = 1000 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(box, "What to do with it");
        box.KeyDown += (_, e) => { if (e.Key != Windows.System.VirtualKey.Enter || box.Text.Trim().Length == 0) return; e.Handled = true; Want("", box.Text.Trim()); };
        box.Loaded += (_, _) => box.Focus(FocusState.Programmatic);
        Put(Look.Side(6, [.. Ways[..3].Select(w => Look.Press(w.Name, () => Want(w.Id, "")))]), Look.Side(6, [.. Ways[3..].Select(w => Look.Press(w.Name, () => Want(w.Id, "")))]), box);
    }

    private void Want(string which, string words)
    {
        if (it.Setup != Setup.Ready || it.KeysAway) { Failed("Eevee isn’t ready yet. Try again in a moment."); return; }
        (way, ask, asking) = (which, words, "selected-" + Guid.NewGuid().ToString("N"));
        it.Signal("touch_up", new JsonObject { ["id"] = asking, ["text"] = text, ["way"] = way, ["ask"] = words });
        Put(Look.Side(10, new ProgressRing { Width = 18, Height = 18 }, Look.Text(way.Length > 0 ? Ways.First(w => w.Id == way).Name : words, "Body", 1)));
    }

    private void Done(string now)
    {
        var words = new ScrollViewer { Content = Look.Chosen(now), MaxHeight = 260 };
        var left = Look.Side(8, way == "explain" ? null : Look.Press("Replace", () => _ = Replace(now), true), Look.Press("Copy", () => { _ = Clip.Put(now); Close(); }));
        Put(words, Look.Spread(4, (left, true), (Look.Icon("arrow_clockwise", "Try again", () => Want(way, ask)), false), (Look.Icon("chevron_left", "Something else", Choose), false)));
    }

    private void Failed(string why) => Put(Look.Text(why), Look.Side(8, way.Length + ask.Length == 0 ? null : Look.Press("Try again", () => Want(way, ask)), Look.Press("Something else", Choose)));

    private async Task Replace(string now)
    {
        if (from is not { } was) return;
        Typing.SetForegroundWindow(was.Window);
        Close();
        for (var i = 0; i < 20 && Typing.GetForegroundWindow() != was.Window; i++) await Task.Delay(50);
        var focus = await Typing.Here();
        if (focus.Window != was.Window || focus.Secret) { await Clip.Put(now); says.Note($"{was.Name} isn’t in front any more, so the new text is copied. Paste it with Ctrl + V."); return; }
        if (await Clip.Paste(now, () => Typing.GetForegroundWindow() == was.Window && Typing.Ctrl('V')) == Clip.End.Left) says.Note($"{was.Name} didn’t take the new text, so it’s copied. Paste it with Ctrl + V.");
    }

    public void Close()
    {
        var old = panel;
        (panel, asking) = (null, "");
        Look.Detached(body);
        old?.Close();
    }

    public void Pose(string done) { way = "clearer"; Done(done); }
}
