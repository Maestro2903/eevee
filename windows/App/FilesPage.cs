using System.IO;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.Storage.FileProperties;

namespace Eevee;

internal sealed partial class FilesPage : Grid
{
    private const int Most = 600;
    private static readonly (string Name, string Icon, Environment.SpecialFolder Of)[] Usual = [("Desktop", "desktop", Environment.SpecialFolder.DesktopDirectory), ("Documents", "document", Environment.SpecialFolder.MyDocuments), ("Pictures", "image", Environment.SpecialFolder.MyPictures), ("Music", "music_note_2", Environment.SpecialFolder.MyMusic), ("Videos", "play", Environment.SpecialFolder.MyVideos)];
    private readonly Assistant it;
    private readonly GridView grid = new() { SelectionMode = ListViewSelectionMode.None, IsItemClickEnabled = true, CanDragItems = true, Padding = new Thickness(18, 0, 18, 24) };
    private readonly StackPanel places = new() { Spacing = 1, Padding = new Thickness(12, 12, 8, 12) };
    private readonly TextBlock title = Look.Text("", "Title", 1), says = Look.Text("", "Quiet");
    private readonly Button up;
    private readonly Dictionary<string, Line> lines = new(StringComparer.OrdinalIgnoreCase);
    private readonly ColumnDefinition left = new() { Width = new GridLength(200) };
    private FileSystemWatcher? watch;
    private string here = "";
    private int turn;

    public FilesPage(Assistant it)
    {
        this.it = it;
        foreach (var (name, icon, at) in Places())
        {
            places.Children.Add(lines[at] = new Line(icon, name, () => Go(at)));
            ToolTipService.SetToolTip(lines[at], name);
        }
        up = Look.Icon("chevron_left", "Up one folder", () => { if (Above() is { } above) Go(above); }, 18);
        var more = Look.Icon("open", "Show in File Explorer", () => App.Show(here), 17);
        var head = Look.Spread(8, (up, false), (title, true), (more, false));
        (head.Margin, says.Margin, says.HorizontalAlignment) = (new Thickness(24, 16, 24, 14), new Thickness(24, 40, 24, 0), HorizontalAlignment.Center);
        var main = new Grid { RowDefinitions = { new RowDefinition { Height = GridLength.Auto }, new RowDefinition() } };
        SetRow(grid, 1);
        SetRow(says, 1);
        foreach (var e in new UIElement[] { head, grid, says }) main.Children.Add(e);
        ColumnDefinitions.Add(left);
        ColumnDefinitions.Add(new ColumnDefinition());
        SetColumn(main, 1);
        Children.Add(new ScrollViewer { Content = places, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden });
        Children.Add(main);
        SizeChanged += (_, e) => left.Width = new GridLength(e.NewSize.Width < 620 ? 62 : 200);
        grid.ItemClick += (_, e) => { if (e.ClickedItem is Tile t) Open(t.At, t.Folder); };
        grid.DragItemsStarting += (_, e) =>
        {
            var paths = e.Items.OfType<Tile>().Select(t => t.At).ToList();
            e.Data.RequestedOperation = DataPackageOperation.Copy;
            e.Data.SetDataProvider(StandardDataFormats.StorageItems, async ask =>
            {
                var hold = ask.GetDeferral();
                try { var all = new List<IStorageItem>(); foreach (var p in paths) all.Add(Directory.Exists(p) ? await StorageFolder.GetFolderFromPathAsync(p) : await StorageFile.GetFileFromPathAsync(p)); ask.SetData(all); }
                catch (Exception x) when (x is IOException or UnauthorizedAccessException or ArgumentException) { }
                finally { hold.Complete(); }
            });
        };
        it.Changed += p => { if (p.HasFlag(Part.Place) && it.Place is Place.Files { At.Length: > 0 } to && to.At != here) Go(to.At); };
        Loaded += (_, _) => { if (it.Place is Place.Files { At.Length: > 0 } to) Go(to.At); else if (here.Length == 0) Go(Places()[0].At); else Look_(); };
        Unloaded += (_, _) => { watch?.Dispose(); watch = null; };
    }

    private static List<(string Name, string Icon, string At)> Places()
    {
        if (App.Demo) return [("Home", "home", Path.Combine(App.Folder, "Folders"))];
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        var all = new List<(string, string, string)> { ("Home", "home", home) };
        foreach (var (name, icon, of) in Usual) if (Environment.GetFolderPath(of) is { Length: > 0 } at && Directory.Exists(at)) all.Add((name, icon, at));
        all.Insert(Math.Min(3, all.Count), ("Downloads", "arrow_download", Path.Combine(home, "Downloads")));
        all.Add(("Eevee’s files", "star", Path.Combine(home, "Eevee")));
        return [.. all.Where(p => Directory.Exists(p.Item3))];
    }

    private string? Above()
    {
        var tops = Places().Select(p => p.At).ToHashSet(StringComparer.OrdinalIgnoreCase);
        return tops.Contains(here) && !here.Equals(Places()[0].At, StringComparison.OrdinalIgnoreCase) ? Places()[0].At : tops.Contains(here) ? null : Path.GetDirectoryName(here);
    }

    private void Open(string at, bool folder) { if (folder) Go(at); else App.Show(at); }

    private void Go(string at)
    {
        here = Path.TrimEndingDirectorySeparator(at);
        foreach (var (place, line) in lines) line.On = place.Equals(here, StringComparison.OrdinalIgnoreCase);
        title.Text = Places().FirstOrDefault(p => p.At.Equals(here, StringComparison.OrdinalIgnoreCase)).Name ?? (Path.GetFileName(here) is { Length: > 0 } name ? name : here);
        up.Visibility = Above() is null ? Visibility.Collapsed : Visibility.Visible;
        watch?.Dispose();
        try { watch = new FileSystemWatcher(here) { EnableRaisingEvents = true }; watch.Created += Turned; watch.Deleted += Turned; watch.Renamed += Turned; }
        catch (Exception e) when (e is IOException or ArgumentException or UnauthorizedAccessException) { watch = null; }
        Look_();
    }

    private void Turned(object _, FileSystemEventArgs __) { var mine = ++turn; DispatcherQueue.TryEnqueue(async () => { await Task.Delay(300); if (mine == turn) Look_(); }); }

    private void Look_()
    {
        var mine = ++turn;
        var at = here;
        says.Text = "";
        _ = Task.Run(() =>
        {
            try
            {
                return (new DirectoryInfo(at).EnumerateFileSystemInfos().Where(f => (f.Attributes & (System.IO.FileAttributes.Hidden | System.IO.FileAttributes.System)) == 0 && !f.Name.StartsWith('.')).Take(5000)
                    .OrderByDescending(f => f is DirectoryInfo).ThenBy(f => f.Name, StringComparer.CurrentCultureIgnoreCase).Take(Most).Select(f => (f.FullName, f is DirectoryInfo)).ToList(), (string?)null);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.SecurityException) { return ([], "Windows is keeping Eevee out of there."); }
        }).ContinueWith(done => DispatcherQueue.TryEnqueue(() =>
        {
            if (mine != turn) return;
            var (all, problem) = done.Result;
            var have = grid.Items.OfType<Tile>().ToDictionary(t => t.At);
            grid.Items.Clear();
            foreach (var (path, folder) in all) grid.Items.Add(have.TryGetValue(path, out var old) && old.Folder == folder ? old : Made(path, folder));
            says.Text = problem ?? (all.Count == 0 ? "This folder is empty" : "");
        }), TaskScheduler.Default);
    }

    private Tile Made(string path, bool folder)
    {
        var t = new Tile(path, folder);
        var menu = new MenuFlyout();
        void Do(string name, string icon, Action act) { var i = new MenuFlyoutItem { Text = name, Icon = Look.Glyph(icon) }; i.Click += (_, _) => act(); menu.Items.Add(i); }
        Do("Open", "open", () => Open(path, folder));
        Do("Show in File Explorer", "folder", () => App.Reveal(path));
        Do("Copy", "copy", () => App.Try(async () =>
        {
            var data = new DataPackage();
            data.SetStorageItems([folder ? await StorageFolder.GetFolderFromPathAsync(path) : await StorageFile.GetFileFromPathAsync(path)]);
            Clipboard.SetContent(data);
        }));
        if (!folder)
        {
            Do("Ask Eevee about it", "chat", () => { it.Go(new Place.Chat()); it.Give([path]); });
            if (FilesPart.Reads(path)) Do("Add to Eevee’s memory", "brain", () => App.Try(() => FilesPart.Add(it, [path])));
        }
        menu.Items.Add(new MenuFlyoutSeparator());
        Do("Move to the Recycle Bin", "delete", () => App.Try(async () =>
        {
            if (!await App.Sure($"Move “{Path.GetFileName(path)}” to the Recycle Bin?", "", "Move")) return;
            try { if (folder) await (await StorageFolder.GetFolderFromPathAsync(path)).DeleteAsync(StorageDeleteOption.Default); else await (await StorageFile.GetFileFromPathAsync(path)).DeleteAsync(StorageDeleteOption.Default); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { it.Report("Windows didn’t let Eevee move that."); }
        }));
        t.ContextFlyout = menu;
        return t;
    }

    private sealed partial class Tile : StackPanel
    {
        public readonly string At;
        public readonly bool Folder;
        private readonly Image picture = new() { Width = 72, Height = 72, HorizontalAlignment = HorizontalAlignment.Center };
        private bool asked;

        public Tile(string at, bool folder)
        {
            (At, Folder, Width, Spacing, Padding) = (at, folder, 116, 6, new Thickness(6, 10, 6, 8));
            var name = Look.Text(Path.GetFileName(at), "Body", 2);
            (name.FontSize, name.TextAlignment, name.MinHeight) = (13, TextAlignment.Center, 34);
            Children.Add(picture);
            Children.Add(name);
            AutomationProperties.SetName(this, (folder ? "Folder " : "") + Path.GetFileName(at));
            ToolTipService.SetToolTip(this, Path.GetFileName(at));
            EffectiveViewportChanged += (tile, e) => { if (!asked && e.BringIntoViewDistanceY < 400) { asked = true; _ = Picture(); } };
        }

        private async Task Picture()
        {
            try
            {
                using var shot = Folder ? await (await StorageFolder.GetFolderFromPathAsync(At)).GetThumbnailAsync(ThumbnailMode.SingleItem, 144, ThumbnailOptions.UseCurrentScale) : await (await StorageFile.GetFileFromPathAsync(At)).GetThumbnailAsync(ThumbnailMode.SingleItem, 144, ThumbnailOptions.UseCurrentScale);
                if (shot is null) return;
                var made = new BitmapImage();
                await made.SetSourceAsync(shot);
                picture.Source = made;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException or ArgumentException) { }
        }
    }
}
