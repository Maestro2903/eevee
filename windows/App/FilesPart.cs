using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Windows.Storage.Pickers;

namespace Eevee;

internal sealed partial class FilesPart : UserControl
{
    public static bool Reads(string path) => Readable.Contains(Path.GetExtension(path).ToLowerInvariant());
    private static readonly string[] Readable = [".pdf", ".docx", ".xlsx", ".pptx", ".md", ".txt", ".rtf", ".csv"];
    public static string Folder { get; } = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Eevee", "Files");
    private readonly Assistant it;
    private readonly StackPanel all = new() { Spacing = 4 };

    public FilesPart(Assistant it)
    {
        this.it = it;
        (HorizontalContentAlignment, Content) = (HorizontalAlignment.Stretch, all);
        Loaded += (_, _) => { it.Changed += Draw; Draw(Part.Extras); };
        Unloaded += (_, _) => it.Changed -= Draw;
    }

    private void Draw(Part what)
    {
        if (!what.HasFlag(Part.Extras)) return;
        all.Children.Clear();
        foreach (var f in it.Files) all.Children.Add(Parts.Row(f.Name, f.Problem ?? "", Look.Press("Open", () => it.OpenHere(Path.Combine(Folder, f.Name)))));
        all.Children.Add(Parts.Row("Resumes, notes or emails you’ve written", "", Look.Side(8, it.Files.Count > 0 ? Look.Press("Open the folder", () => it.OpenHere(Folder)) : null, Look.Press("Add files", () => App.Try(Pick)))));
        Parts.Gather(all);
    }

    private async Task Pick()
    {
        var ask = new FileOpenPicker(XamlRoot.ContentIslandEnvironment.AppWindowId) { SuggestedStartLocation = PickerLocationId.DocumentsLibrary };
        foreach (var r in Readable) ask.FileTypeFilter.Add(r);
        await Add(it, [.. (await ask.PickMultipleFilesAsync()).Select(f => f.Path)]);
    }

    public static async Task Add(Assistant it, IReadOnlyList<string> paths)
    {
        var (added, refused) = (0, new List<string>());
        foreach (var from in paths)
        {
            var to = Path.Combine(Folder, Path.GetFileName(from));
            if (!Readable.Contains(Path.GetExtension(from), StringComparer.OrdinalIgnoreCase)) { refused.Add(Path.GetFileName(from)); continue; }
            try
            {
                Directory.CreateDirectory(Folder);
                if (Path.GetFullPath(from).Equals(Path.GetFullPath(to), StringComparison.OrdinalIgnoreCase)) continue;
                if (File.Exists(to)) await (await Windows.Storage.StorageFile.GetFileFromPathAsync(to)).DeleteAsync(Windows.Storage.StorageDeleteOption.Default);
                await Task.Run(() => File.Copy(from, to));
                added++;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException) { refused.Add(Path.GetFileName(from)); }
        }
        if (added > 0) { it.Signal("files_changed"); it.Mention(added == 1 ? "Eevee knows that file now." : $"Eevee knows {added} more files now."); }
        if (refused.Count > 0) it.Report($"Eevee couldn’t add {string.Join(", ", refused)}. It reads PDF, Word, Excel, PowerPoint, text, Markdown and CSV files.");
    }
}

internal sealed partial class BackupPart : UserControl
{
    private readonly Assistant it;
    private readonly StackPanel all = new() { Spacing = 12 };
    private readonly PasswordBox words = new() { Header = "Password", PlaceholderText = $"At least {Assistant.ShortestWords} characters" }, again = new() { Header = "Password again" };
    private string? path;
    private bool saves;
    private Button? go;

    public BackupPart(Assistant it)
    {
        this.it = it;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = Look.Boxed("Card", all, Look.All(16));
        words.PasswordChanged += (_, _) => Ready();
        again.PasswordChanged += (_, _) => Ready();
        Loaded += (_, _) => { it.Changed += Changed; Draw(); };
        Unloaded += (_, _) => { it.Changed -= Changed; it.ClearBackup(); Leave(); };
    }

    private void Changed(Part what) { if (!what.HasFlag(Part.Extras)) return; if (it.Backup is BackupState.Saved or BackupState.Back) Leave(); Draw(); }
    private void Leave() => (path, words.Password, again.Password) = (null, "", "");
    private void Ready() { if (go is not null) go.IsEnabled = words.Password.Length >= Assistant.ShortestWords && (!saves || words.Password == again.Password) && it.Backup is not BackupState.Busy; }

    private void Draw()
    {
        all.Children.Clear();
        if (path is null)
        {
            all.Children.Add(Look.Text("Memories, chats, skills and routines. Keys and sign-ins aren’t in it.", "Quiet"));
            all.Children.Add(Look.Side(8, Look.Press("Save a backup", () => App.Try(() => Choose(true))), Look.Press("Bring one back", () => App.Try(() => Choose(false)))));
        }
        else
        {
            all.Children.Add(Look.Text(Path.GetFileName(path), "Strong", 1));
            all.Children.Add(Look.Detached(words));
            if (saves) { all.Children.Add(Look.Detached(again)); all.Children.Add(Look.Text("Nobody can open the backup without it, and it can’t be reset.", "Quiet")); }
            go = Look.Press(saves ? "Save" : "Bring it back", () => { if (path is not { } to) return; if (saves) it.SaveBackup(to, words.Password); else it.OpenBackup(to, words.Password); }, true);
            var cancel = Look.Press("Cancel", () => { Leave(); it.ClearBackup(); Draw(); });
            cancel.IsEnabled = it.Backup is not BackupState.Busy;
            all.Children.Add(Look.Side(8, go, cancel, it.Backup is BackupState.Busy ? new ProgressRing { Width = 18, Height = 18 } : null));
            Ready();
        }
        if (it.Backup switch { BackupState.Saved s => $"Saved, {s.Size}.", BackupState.Back b => b.What, BackupState.Failed f => f.Why, _ => "" } is { Length: > 0 } said) all.Children.Add(Look.Text(said, it.Backup is BackupState.Failed ? "Wrong" : "Quiet"));
    }

    private async Task Choose(bool save)
    {
        it.ClearBackup();
        var window = XamlRoot.ContentIslandEnvironment.AppWindowId;
        string? picked;
        if (save)
        {
            var ask = new FileSavePicker(window) { SuggestedStartLocation = PickerLocationId.DocumentsLibrary, SuggestedFileName = $"Eevee {DateTime.Now:yyyy-MM-dd}", DefaultFileExtension = ".eeveebackup" };
            ask.FileTypeChoices.Add("Eevee backup", [".eeveebackup"]);
            picked = (await ask.PickSaveFileAsync())?.Path;
        }
        else
        {
            var ask = new FileOpenPicker(window) { SuggestedStartLocation = PickerLocationId.DocumentsLibrary };
            ask.FileTypeFilter.Add(".eeveebackup");
            picked = (await ask.PickSingleFileAsync())?.Path;
        }
        if (string.IsNullOrEmpty(picked)) return;
        Leave();
        (path, saves) = (picked, save);
        Draw();
    }
}
