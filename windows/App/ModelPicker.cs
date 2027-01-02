using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace Eevee;

internal sealed partial class ModelPicker : Flyout
{
    private readonly Assistant it;
    private readonly Action<Service, string>? pick;
    private readonly TextBox find = new() { PlaceholderText = "Search models" };
    private readonly ListView list = new() { SelectionMode = ListViewSelectionMode.Single, IsItemClickEnabled = true, MaxHeight = 360 };
    private readonly SelectorBar effort = new();
    private readonly StackPanel weighs;
    private bool filling;

    public ModelPicker(Assistant it, Action<Service, string>? pick = null)
    {
        (this.it, this.pick) = (it, pick);
        Placement = FlyoutPlacementMode.TopEdgeAlignedLeft;
        AutomationProperties.SetName(find, "Search models");
        foreach (var (id, name) in Model.Efforts) effort.Items.Add(new SelectorBarItem { Text = name, Tag = id });
        effort.SelectionChanged += (_, _) => { if (!filling && effort.SelectedItem?.Tag is string e) it.Weigh(e); };
        weighs = Look.Side(8, Look.Text("Effort", "Quiet"), effort);
        ((FrameworkElement)weighs.Children[0]).VerticalAlignment = VerticalAlignment.Center;
        find.TextChanged += (_, _) => Fill();
        list.ItemClick += (_, e) => { if (e.ClickedItem is FrameworkElement { Tag: (Service s, string m) }) { if (this.pick is null) it.Think(s, m); else this.pick(s, m); Hide(); } };
        (find.Margin, weighs.Margin) = (new Thickness(4, 4, 4, 0), new Thickness(16, 0, 4, 0));
        var all = Look.Stack(8, find, list, pick is null ? weighs : null);
        all.Width = 352;
        var around = new Style(typeof(FlyoutPresenter));
        around.Setters.Add(new Setter(FlyoutPresenter.PaddingProperty, new Thickness(7)));
        around.Setters.Add(new Setter(FrameworkElement.MaxWidthProperty, 400.0));
        around.Setters.Add(new Setter(FlyoutPresenter.CornerRadiusProperty, new CornerRadius(8)));
        FlyoutPresenterStyle = around;
        Content = all;
        Opened += async (_, _) => { find.Text = ""; Fill(); find.Focus(FocusState.Programmatic); await it.Ring.Stock(); Fill(); };
        it.Changed += p => { if (p.HasFlag(Part.Model) && IsOpen) Fill(); };
    }

    private void Fill()
    {
        filling = true;
        var (now, query) = (it.Thinks, find.Text.Trim());
        list.Items.Clear();
        foreach (var c in it.Ring.Companies)
        {
            var models = c.Models.Where(m => query.Length == 0 || query.Split(' ').All(q => $"{c.Service.Name} {m.Name} {m.Id}".Contains(q, StringComparison.OrdinalIgnoreCase))).Take(200).ToList();
            if (models.Count == 0 && (query.Length > 0 || c.Models.Count > 0)) continue;
            var head = Look.Side(8, Look.Logo(c.Service, 16), Look.Text(c.Service.Name, "Small"));
            head.Padding = new Thickness(0, 8, 0, 4);
            list.Items.Add(new ListViewItem { Content = head, IsHitTestVisible = false, IsTabStop = false, MinHeight = 0 });
            if (models.Count == 0) { list.Items.Add(new ListViewItem { Content = Look.Text(c.Failed ? "Its models couldn’t be loaded." : "Loading", "Quiet"), IsHitTestVisible = false, IsTabStop = false }); continue; }
            foreach (var m in models)
            {
                var about = string.Join(", ", new[] { m.About, m.Room is int r ? Model.Size(r) + " context" : "" }.Where(x => x.Length > 0));
                var row = Look.Stack(1, Look.Text(m.Name, "Body", 1), about.Length > 0 ? Look.Text(about, "Small", 1) : null);
                (row.Tag, row.Padding) = ((c.Service, m.Id), new Thickness(0, 6, 0, 6));
                list.Items.Add(row);
                if (pick is null && now.Company == c.Service.Id && now.Model == m.Id) list.SelectedItem = row;
            }
        }
        weighs.Visibility = Model.CanWeigh(now.Model) ? Visibility.Visible : Visibility.Collapsed;
        effort.SelectedItem = effort.Items.FirstOrDefault(i => (string)i.Tag == now.Effort);
        filling = false;
    }
}
