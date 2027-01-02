using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Shapes;

namespace Eevee;

internal sealed partial class TalkBar : UserControl
{
    private readonly Assistant it;
    private readonly Rectangle[] bars = [.. Enumerable.Range(0, 5).Select(_ => new Rectangle { Width = 3, Height = 4, RadiusX = 1.5, RadiusY = 1.5, VerticalAlignment = VerticalAlignment.Center, Style = Look.Style("Bar") })];
    private readonly TextBlock word = Look.Text("", "Body", 1);
    private readonly Button mute, stop;
    private readonly DispatcherTimer beat = new() { Interval = TimeSpan.FromMilliseconds(60) };
    private double at;

    public TalkBar(Assistant it, bool captions)
    {
        this.it = it;
        Captions = captions;
        var wave = Look.Side(3, [.. bars]);
        (wave.Height, wave.Width, wave.VerticalAlignment) = (20, 27, VerticalAlignment.Center);
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        AutomationProperties.SetLiveSetting(word, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Off);
        mute = Look.Icon("\uE720", "Mute", () => it.Muted = !it.Muted, 16);
        stop = Look.Icon("\uEE95", "Stop this answer", it.Interrupt, 14);
        var end = Look.Icon("\uE711", "End the conversation", it.EndTalk, 14);
        Content = Look.Spread(12, (wave, false), (word, true), (Look.Side(4, mute, stop, end), false));
        Height = 32;
        beat.Tick += (_, _) => Beat();
        Loaded += (_, _) => { it.Changed += Draw; Draw(Part.All); };
        Unloaded += (_, _) => { it.Changed -= Draw; beat.Stop(); };
    }

    public bool Captions { get; }

    private void Draw(Part what)
    {
        if ((what & (Part.Voice | Part.Phase | Part.Chat)) == 0) return;
        if (it.Talking) beat.Start(); else beat.Stop();
        var state = it.Muted && it.Phase == Phase.Listening ? "Muted" : it.Phase switch { Phase.Thinking => "Thinking", Phase.Working => "Working", Phase.Speaking => "Speaking", _ => "Listening" };
        word.Text = Captions && it.Caption.Length > 0 ? it.Caption : state;
        ((FontIcon)mute.Content).Glyph = it.Muted ? "\uE74F" : "\uE720";
        AutomationProperties.SetName(mute, it.Muted ? "Unmute" : "Mute");
        ToolTipService.SetToolTip(mute, it.Muted ? "Unmute" : "Mute");
        var works = it.Phase is Phase.Thinking or Phase.Working or Phase.Speaking;
        (stop.Opacity, stop.IsEnabled) = (works ? 1 : 0, works);
    }

    private void Beat()
    {
        at += 0.06;
        var loud = it.Phase switch { Phase.Listening => it.Level, Phase.Speaking => 0.55 + 0.25 * Math.Sin(at * 5), _ => 0.12 };
        for (var i = 0; i < bars.Length; i++) bars[i].Height = 4 + 15 * loud * (0.55 + 0.45 * Math.Sin(at * 9 + i * 1.7));
    }
}
