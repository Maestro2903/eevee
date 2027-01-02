using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Eevee;

internal sealed partial class ComputersPart : UserControl
{
    private readonly Assistant it;
    private readonly StackPanel all = new() { Spacing = 4 };

    public ComputersPart(Assistant it)
    {
        this.it = it;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = all;
        Draw();
    }

    private void Draw()
    {
        all.Children.Clear();
        foreach (var c in it.Computers) all.Children.Add(Parts.Row(c.Name, c.Address, Parts.Named(Look.Press("Remove", () => { it.RemoveComputer(c); Draw(); }), "Remove " + c.Name)));
        Parts.Gather(all);
        var (name, address) = (new TextBox { PlaceholderText = "Home server" }, new TextBox { PlaceholderText = "user@host" });
        AutomationProperties.SetName(name, "Name");
        AutomationProperties.SetName(address, "SSH address");
        var wrong = Look.Text("Use a new name, and an address like user@host or user@host:22.", "Wrong");
        wrong.Visibility = Visibility.Collapsed;
        var row = new Grid { ColumnSpacing = 8, ColumnDefinitions = { new ColumnDefinition(), new ColumnDefinition(), new ColumnDefinition { Width = GridLength.Auto } } };
        var add = Look.Press("Add", () => { if (it.AddComputer(name.Text, address.Text)) Draw(); else wrong.Visibility = Visibility.Visible; });
        Grid.SetColumn(address, 1);
        Grid.SetColumn(add, 2);
        foreach (var e in new UIElement[] { name, address, add }) row.Children.Add(e);
        all.Children.Add(Parts.Card(Look.Stack(10, row, wrong, Look.Text("Sign in with an SSH key first.", "Small"))));
    }
}

internal sealed partial class ShortcutsPart : UserControl
{
    private static readonly (string, string)[] Window =
    [
        ("Search everything", "Ctrl + K"), ("New chat", "Ctrl + N"), ("Talk to Eevee, or stop", "Ctrl + T"), ("Stop what Eevee’s doing", "Ctrl + ."), ("Home, Mail, Music, Files, Routines", "Ctrl + 1 to 5"),
        ("Show or hide the sidebar", "Ctrl + B"), ("Bigger or smaller text in the chat", "Ctrl + plus or minus"), ("Settings", "Ctrl + ,"),
    ];

    public ShortcutsPart(params Border[] anywhere)
    {
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        var all = Look.Stack(10, Parts.Head("Anywhere"));
        foreach (var b in anywhere) all.Children.Add(b);
        all.Children.Add(Parts.Head("In the window"));
        foreach (var (what, keys) in Window) all.Children.Add(Parts.Row(what, "", Cap(keys)));
        Parts.Gather(all);
        Content = all;
    }

    private static Border Cap(string keys)
    {
        var t = Look.Text(keys, "Medium", 1);
        t.FontSize = 13;
        return new Border { Style = Look.Style("Face"), CornerRadius = new CornerRadius(7), Padding = new Thickness(9, 4, 9, 5), Child = t };
    }
}

internal sealed partial class PrivacyPart : UserControl
{
    public PrivacyPart(Assistant it)
    {
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        static Grid None() => new();
        Loaded += (_, _) =>
        {
            var chats = it.Talks.Count == 1 ? "1 saved chat" : $"{it.Talks.Count}{(it.MoreTalks ? "+" : "")} saved chats";
            var all = Look.Stack(10, Parts.Head("Leaves this PC"),
                Parts.Row("To " + it.Ring.Mind.Name, "The conversation, what Eevee remembers, how you write, and any file, email or screen you ask about.", None()),
                it.Ring.Speech == Service.ThisPC ? null : Parts.Row("To " + it.Ring.Speech.Name, "Your voice after you say “Eevee”, what Eevee says back, and names to listen for.", None()),
                Parts.Head("Stays on this PC"),
                Parts.Row("Listening for its name", "Nothing is sent until Eevee hears it.", None()),
                Parts.Row("Keys and passwords", it.Vault is { On: true } ? "Locked on your Cloudflare. Eevee never reads files that hold them." : "Locked by Windows for your account. Eevee never reads files that hold them.", None()),
                Parts.Row("Eevee’s own browser", "Its sign-ins and history.", Parts.Named(Look.Press("Clear", () => App.Try(async () => { await (App.Reach?.Browser().Forget() ?? Task.CompletedTask); it.Mention("Eevee’s browser is empty now."); })), "Clear Eevee’s browser")),
                Parts.Row(chats, "", Parts.Named(Look.Press("Delete all", () => App.Try(async () => { if (await App.Sure("Delete all chats?", "You can’t undo this. Eevee’s memory of you stays.", "Delete all")) it.DeleteAll(); })), "Delete all chats")),
                Look.Side(0, Look.Press("Read more about privacy", () => App.Web("https://github.com/Maestro2903/eevee/blob/main/docs/privacy.md"))));
            Parts.Gather(all);
            Content = all;
        };
    }
}
