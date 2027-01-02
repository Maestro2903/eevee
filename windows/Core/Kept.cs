using System.Text.Json;
using System.Text.Json.Nodes;

namespace Eevee;

public interface ISafe
{
    string Read(string name);
    bool Write(string name, string value);
}

public sealed class Memory : ISafe
{
    private readonly Dictionary<string, string> all = [];
    public string Read(string name) => all.GetValueOrDefault(name, "");
    public bool Write(string name, string value) { if (value.Length == 0) all.Remove(name); else all[name] = value; return true; }
}

public sealed class Prefs
{
    private readonly string? file;
    private readonly JsonObject all;

    public Prefs(string? file = null)
    {
        this.file = file;
        try { all = file is not null && File.Exists(file) ? Json.Read(File.ReadAllText(file)) ?? [] : []; } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { all = []; }
    }

    public string Text(string name, string usual = "") => all.Has(name) ? all.Text(name) : usual;
    public void Hold(string name, string value) => Put(name, JsonValue.Create(value));
    public bool Has(string name) => all.Has(name);
    public bool Yes(string name, bool usual = false) => all.Has(name) ? all.Yes(name) : usual;
    public JsonNode? Raw(string name) => all[name]?.DeepClone();
    public double Number(string name, double usual) => all.Number(name) ?? usual;
    public void Set(string name, string? value) => Put(name, string.IsNullOrEmpty(value) ? null : JsonValue.Create(value));
    public void Set(string name, bool value) => Put(name, JsonValue.Create(value));
    public void Set(string name, double value) => Put(name, JsonValue.Create(value));

    public void Put(string name, JsonNode? value)
    {
        if (value is null) all.Remove(name); else all[name] = value;
        if (file is null) return;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            File.WriteAllText(file + ".new", all.ToJsonString(new JsonSerializerOptions { WriteIndented = true }));
            File.Move(file + ".new", file, true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}
