using System.Globalization;
using System.Text.Json.Nodes;

namespace Eevee;

public abstract record BackupState
{
    public sealed record Still : BackupState;
    public sealed record Busy(bool Saves) : BackupState;
    public sealed record Saved(string Size) : BackupState;
    public sealed record Back(string What) : BackupState;
    public sealed record Failed(string Why) : BackupState;
}

public sealed record KnownFile(string Name, string? Problem);

public sealed partial class Assistant
{
    private static readonly string[] Settings = ["answersAloud", "callsYou", "captions", "color", "expectsNames", "shape", "sharesMic", "textSize", "dictationTidies", "english", "name", "theme", "wake"];
    public const int ShortestWords = 8;
    private string readingAs = "", backupAs = "";
    private bool spoke;

    public string? Reading { get; private set; }
    public BackupState Backup { get; private set; } = new BackupState.Still();
    public IReadOnlyList<KnownFile> Files { get; private set; } = [];

    public void ReadAloud(string text)
    {
        if (Reading == text) { StopReading(); return; }
        StopReading();
        if (line is not null || Dictating || sound is null || Setup != Setup.Ready || NoKeys()) return;
        (Reading, readingAs, spoke) = (text, Guid.NewGuid().ToString("N"), false);
        brain.Send("read_aloud", new JsonObject { ["text"] = text, ["id"] = readingAs });
        Say(Part.Chat);
    }

    public void StopReading()
    {
        if (Reading is null) return;
        sound?.Hush();
        ReadOut();
    }

    private void ReadOut()
    {
        (Reading, readingAs, ended) = (null, "", Now());
        Say(Part.Chat);
        later(TimeSpan.FromSeconds(1.3), () => { if (Reading is null && line is null) _ = Listen(); });
    }

    public void SaveBackup(string path, string words) => Back("back_up", true, path, words, new JsonObject(Settings.Where(prefs.Has).Select(s => KeyValuePair.Create(s, prefs.Raw(s)))));
    public void OpenBackup(string path, string words) => Back("restore_backup", false, path, words, null);

    private void Back(string what, bool saves, string path, string words, JsonObject? settings)
    {
        if (Backup is BackupState.Busy || Setup != Setup.Ready || NoKeys()) return;
        (backupAs, Backup) = (Guid.NewGuid().ToString("N"), new BackupState.Busy(saves));
        var all = new JsonObject { ["id"] = backupAs, ["path"] = path, ["words"] = words };
        if (settings is not null) all["settings"] = settings;
        brain.Send(what, all);
        Say(Part.Extras);
    }

    public void OpenHere(string path) => Opens?.Invoke(path);
    public void ClearBackup() { if (Backup is not BackupState.Busy) Backup = new BackupState.Still(); }

    public static string Added(JsonObject added)
    {
        var parts = new (string Key, string One, string Many)[] { ("chats", "chat", "chats"), ("facts", "fact", "facts"), ("routines", "routine, turned off", "routines, turned off"), ("skills", "skill", "skills"), ("words", "word", "words") }
            .Select(p => added.Whole(p.Key) is > 0 and var n ? $"{n} {(n == 1 ? p.One : p.Many)}" : "").Where(p => p.Length > 0).ToList();
        return parts.Count == 0 ? "Everything in it was here already." : "Added " + (parts.Count == 1 ? parts[0] : string.Join(", ", parts[..^1]) + " and " + parts[^1]) + ".";
    }

    private bool FromExtras(JsonObject e)
    {
        switch (e.Text("type"))
        {
            case "read_out":
                if (Reading is null || e.Text("of") != readingAs) return true;
                try { if (Pcm.Wav(Convert.FromBase64String(e.Text("audio"))) is { } wav) { spoke = true; sound?.Speak(Pcm.At(wav.Sound, wav.Rate, Playback.Rate)); } } catch (FormatException) { }
                if (!e.Yes("last")) return true;
                if (!spoke) { ReadOut(); return true; }
                var mine = readingAs;
                later(TimeSpan.FromSeconds((sound?.SpeaksFor ?? 0) + 0.2), () => { if (readingAs == mine) ReadOut(); });
                return true;
            case "backed_up":
                if (Backup is not BackupState.Busy || e.Text("id") != backupAs) return true;
                if (e.Text("problem") is { Length: > 0 } why) Backup = new BackupState.Failed(why);
                else if (e.Inside("added") is { } added)
                {
                    var changed = false;
                    foreach (var s in Settings) if (!prefs.Has(s) && added.Inside("settings")?[s] is JsonValue v) { prefs.Put(s, v.DeepClone()); changed = true; }
                    Backup = new BackupState.Back(Added(added) + (changed ? " Quit and open Eevee again for its settings." : ""));
                }
                else Backup = new BackupState.Saved(((e.Number("size") ?? 0) / 1e6) is var mb && mb >= 1 ? mb.ToString("0.0", CultureInfo.CurrentCulture) + " MB" : Math.Ceiling((e.Number("size") ?? 0) / 1000).ToString("0", CultureInfo.CurrentCulture) + " KB");
                Say(Part.Extras);
                return true;
            case "files":
                Files = [.. e.Objects("items").Where(f => f.Text("name").Length > 0).Select(f => new KnownFile(f.Text("name"), f.Text("problem") is { Length: > 0 } p ? p : null))];
                Say(Part.Extras);
                return true;
            default: return false;
        }
    }
}
