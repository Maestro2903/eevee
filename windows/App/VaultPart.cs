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
        FrameworkElement act = v?.State == VaultState.Busy ? new ProgressRing { Width = 18, Height = 18 }
            : on ? Look.Text("Connected", "Quiet") : can ? Look.Press("Move them", () => App.Try(() => v!.TurnOn()), true) : Look.Press("Connect Cloudflare", () => it.Introduce(SetupStep.Cloud), true);
        var about = on ? "Locked on your Cloudflare. Only this PC and the phones you add can open them." : can ? "" : "Still on this PC. Connect your Cloudflare, so your phone works without it.";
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
