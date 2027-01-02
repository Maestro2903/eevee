using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Eevee;

internal sealed partial class SetupPage : UserControl
{
    public SetupPage(Assistant it)
    {
        var flower = new Flower(88) { HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(-4, 0, 0, 0) };
        var key = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch };
        var about = Look.Text("", "Quiet");
        var which = new ComboBox { HorizontalAlignment = HorizontalAlignment.Stretch, MinHeight = 40 };
        AutomationProperties.SetName(which, "AI provider");
        foreach (var s in Service.Minds)
        {
            var row = Look.Side(10, Look.Logo(s, 18), Look.Text(s.Name));
            row.Tag = s;
            foreach (var c in row.Children.OfType<FrameworkElement>()) c.VerticalAlignment = VerticalAlignment.Center;
            which.Items.Add(row);
        }
        which.SelectionChanged += (_, _) => { if (which.SelectedItem is FrameworkElement { Tag: Service s }) { if (it.Ring.Works(s)) { it.Ring.Use(s); return; } about.Text = s.About; key.Content = Look.Boxed("Card", new KeyBox(it.Ring, s, s == Service.OpenRouter ? it.SignInToOpenRouter : s == Service.ChatGPT ? it.SignInToChatGPT : null), Look.All(16)); } };
        which.SelectedIndex = Service.Minds.ToList().IndexOf(it.Ring.Mind);
        var all = Look.Stack(24, flower, Look.Stack(6, Look.Text("Hi, I’m Eevee", "Title"), Look.Text("Choose the AI I think with. Your key is locked on this PC, and the company bills you directly.", "Quiet")), Look.Stack(8, which, about), key);
        (all.MaxWidth, all.Padding, all.VerticalAlignment) = (560, new Thickness(24), VerticalAlignment.Center);
        Content = Look.Boxed("Page", Look.Scroll(all));
    }
}
