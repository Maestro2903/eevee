using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;

namespace Eevee;

internal sealed partial class KeyBox : UserControl
{
    private readonly KeyRing ring;
    private readonly Service service;
    private readonly PasswordBox key = new() { PlaceholderText = "Paste the key", MinWidth = 220 };
    private readonly TextBox address = new() { PlaceholderText = "http://localhost:11434/v1" };
    private readonly Button connect, remove, bill;
    private readonly ProgressRing busy = new() { Width = 18, Height = 18 };
    private readonly TextBlock said = Look.Text("", "Quiet");
    private readonly StackPanel entry, state, acts;

    public KeyBox(KeyRing ring, Service service, Func<Task>? signIn = null)
    {
        (this.ring, this.service) = (ring, service);
        var own = service == Service.Own;
        AutomationProperties.SetName(key, $"{service.Name} key");
        AutomationProperties.SetName(address, "Address");
        connect = Look.Press("Connect", Take, true);
        remove = Look.Press("Disconnect", () => ring.Forget(service));
        bill = Look.Press("Add credit", () => App.Web(service.Billing ?? service.Page));
        key.KeyDown += (_, e) => { if (e.Key == VirtualKey.Enter) Take(); };
        address.KeyDown += (_, e) => { if (e.Key == VirtualKey.Enter) Take(); };
        if (own) { key.PlaceholderText = "Key, if it needs one"; address.Text = ring.OwnAddress; }
        var get = Look.Press(own ? "How to set it up" : $"Get a key at {service.Name}", () => App.Web(service.Page));
        var plan = service == Service.ChatGPT;
        if (plan) get.Visibility = Visibility.Collapsed;
        var paste = Look.Spread(8, (key, true), (connect, false));
        entry = Look.Stack(12, signIn is null ? null : Look.Side(0, Look.Press(plan ? "Continue with ChatGPT" : $"Sign in with {service.Name}", () => App.Try(signIn), true)), Look.Text(signIn is null || plan ? service.Steps : "Or paste a key.", "Quiet"), get, own ? address : null, plan ? null : paste);
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        state = Look.Side(10, busy, said);
        acts = Look.Side(8, bill, remove);
        Content = Look.Stack(12, entry, state, acts);
        said.VerticalAlignment = VerticalAlignment.Center;
        said.MaxWidth = 520;
        ring.Changed += Draw;
        Unloaded += (_, _) => ring.Changed -= Draw;
        Loaded += (_, _) => { ring.Changed -= Draw; ring.Changed += Draw; Draw(); };
        Draw();
    }

    private void Take()
    {
        if (ring.State(service) is KeyState.Checking) return;
        if (service == Service.Own) _ = ring.SetOwn(address.Text, key.Password); else _ = ring.Take(key.Password, service);
    }

    private void Draw()
    {
        var now = ring.State(service);
        busy.Visibility = now is KeyState.Checking ? Visibility.Visible : Visibility.Collapsed;
        connect.IsEnabled = now is not KeyState.Checking;
        entry.Visibility = now is KeyState.Works ? Visibility.Collapsed : Visibility.Visible;
        remove.Visibility = now is KeyState.Works ? Visibility.Visible : Visibility.Collapsed;
        bill.Visibility = now is KeyState.Problem { Billing: true } ? Visibility.Visible : Visibility.Collapsed;
        said.Style = Look.Style(now is KeyState.Problem ? "Wrong" : "Quiet");
        said.Text = now switch { KeyState.Checking => $"Trying it with {service.Name}", KeyState.Problem p => p.Why, KeyState.Works w => w.Hint.Length > 0 ? $"Connected, {w.Hint}" : "Connected", _ => ring.Moved is { } moved && moved.From == service ? moved.Words : "" };
        said.Visibility = said.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        state.Visibility = said.Visibility;
        acts.Visibility = remove.Visibility == Visibility.Visible || bill.Visibility == Visibility.Visible ? Visibility.Visible : Visibility.Collapsed;
        if (now is KeyState.Works) key.Password = "";
    }
}
