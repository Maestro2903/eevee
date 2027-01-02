using System.Text.Json;
using System.Text.Json.Nodes;

namespace Eevee;

public static class Json
{
    public static JsonObject? Read(string text)
    {
        try { return JsonNode.Parse(text) as JsonObject; } catch (JsonException) { return null; }
    }

    private static JsonNode? At(this JsonObject o, string key)
    {
        try { return o.TryGetPropertyValue(key, out var v) ? v : null; } catch (ArgumentException) { return null; }
    }

    public static string Text(this JsonObject o, string key) => o.At(key) is JsonValue v && v.GetValueKind() == JsonValueKind.String ? v.GetValue<string>() : "";
    public static bool Yes(this JsonObject o, string key) => o.At(key) is JsonValue v && v.GetValueKind() == JsonValueKind.True;
    public static double? Number(this JsonObject o, string key) => o.At(key) is JsonValue v && v.GetValueKind() == JsonValueKind.Number && v.TryGetValue<JsonElement>(out var e) && e.TryGetDouble(out var d) ? d : o.At(key) is JsonValue w && w.TryGetValue<double>(out var x) ? x : o.At(key) is JsonValue i && i.TryGetValue<int>(out var n) ? n : null;
    public static int? Whole(this JsonObject o, string key) => o.Number(key) is double d && d is >= int.MinValue and <= int.MaxValue ? (int)d : null;
    public static JsonObject? Inside(this JsonObject o, string key) => o.At(key) as JsonObject;
    public static IReadOnlyList<JsonObject> Objects(this JsonObject o, string key) => o.At(key) is JsonArray a ? [.. a.OfType<JsonObject>()] : [];
    public static IReadOnlyList<string> Texts(this JsonObject o, string key) => o.At(key) is JsonArray a ? [.. a.Select(x => x is JsonValue v && v.GetValueKind() == JsonValueKind.String ? v.GetValue<string>() : x?.ToJsonString() ?? "")] : [];
    public static bool Has(this JsonObject o, string key) => o.At(key) is not null;
}
