using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Eevee;

internal sealed partial class VaultPart : UserControl
{
    private readonly Assistant it;
    private string drawn = "";

    public VaultPart(Assistant it)
    {
        this.it = it;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Loaded += (_, _) => { it.Changed += Draw; drawn = ""; Draw(Part.Model); };
        Unloaded += (_, _) => it.Changed -= Draw;
    }

    private void Draw(Part what)
    {
        if ((what & (Part.Model | Part.Phones)) == 0) return;
        var v = it.Vault;
        var now = $"{v?.On} {v?.State} {v?.Why} {v?.HasRelay}";
        if (now == drawn) return;
        drawn = now;
        var (on, can) = (v?.On == true, v is not null && (v.HasRelay || v.On));
        FrameworkElement act;
        if (v?.State == VaultState.Busy) act = new ProgressRing { Width = 18, Height = 18 };
        else
        {
            var where = new ComboBox { MinWidth = 180, IsEnabled = can };
            foreach (var name in new[] { "This PC", "Your Cloudflare" }) where.Items.Add(new ComboBoxItem { Content = name });
            where.SelectedIndex = on ? 1 : 0;
            where.SelectionChanged += (_, _) => { if (v is not null && where.SelectedIndex == 1 != v.On) App.Try(() => v.On ? v.TurnOff() : v.TurnOn()); };
            AutomationProperties.SetName(where, "Where your keys are kept");
            act = where;
        }
        var about = on ? "Locked. Only this PC can open them, and phones you allow open the AI and voice keys." : can ? "" : "Connect Cloudflare under Phone to keep them there.";
        var row = Look.Spread(16, (Look.Stack(1, Look.Text("All keys and sign-ins"), about.Length > 0 ? Look.Text(about, "Small") : null), true), (act, false));
        row.MinHeight = 36;
        var more = v is null ? null : v.State switch
        {
            VaultState.Failed => Look.Stack(8, Look.Text(v.Why, "Wrong"), on ? Look.Press("Paste them again on this PC", () => App.Try(async () => { if (await App.Sure("Paste every key again?", "Eevee stops using the keys on your Cloudflare, and asks for each one on this PC.", "Stop using Cloudflare")) v.StartAgain(); })) : null),
            VaultState.Old => Look.Stack(0, Look.Text(v.Why, "Wrong")),
            VaultState.Others => Look.Stack(8, Look.Text(v.Why, "Wrong"), Look.Press("Replace them", () => App.Try(() => v.TurnOn(true)))),
            _ => null,
        };
        Content = Parts.Card(more is null ? row : Look.Stack(12, row, more));
    }
}
