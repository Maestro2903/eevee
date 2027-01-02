namespace Eevee;

public static class Asking
{
    public static string Title(Card card)
    {
        var d = card.Data;
        var f = d.Inside("fields") ?? [];
        var many = f.Text("what").Split('\n').Length > 1;
        var (waiting, acting, done) = d.Text("verb") switch
        {
            "send" => ("Send this email?", "Sending", "Email sent"),
            "change_event" => ("Change this event?", "Changing", "Event changed"),
            "delete_event" => (many ? $"Delete these {f.Text("what").Split('\n').Length} events?" : "Delete this event?", "Deleting", many ? "Events deleted" : "Event deleted"),
            "event" => ("Send this invitation?", "Inviting", "Invitation sent"),
            "message" => ($"Send this on {Or(f.Text("on"), "WhatsApp")}?", "Sending", "Message sent"),
            "unsend" => ($"Unsend this on {Or(f.Text("on"), "WhatsApp")}?", "Unsending", "Message unsent"),
            "control" => ($"Let Eevee use {Or(f.Text("app"), "this app")}?", "Running", "Done"),
            "press" => ($"Press {Or(f.Text("label"), "this")} in {Or(f.Text("app"), "the app")}?", "Running", "Done"),
            "tool" => (f.Text("app") == "Eevee" ? "Do this?" : $"Let Eevee do this in {Or(f.Text("app"), "this service")}?", "Running", "Done"),
            _ => ($"Run this on {Or(f.Text("on"), "your PC")}?", "Running", "Done"),
        };
        return d.Text("status") switch { "" or "waiting" => waiting, "acting" => acting, "done" => done, "cancelled" or "rejected" => "Cancelled", _ => "That didn’t work" };
    }

    public static string Action(string verb) => verb switch { "change_event" => "Change", "delete_event" => "Delete", "event" => "Invite", "send" or "message" => "Send", "unsend" => "Unsend", "control" or "tool" => "Allow", "press" => "Press", _ => "Run" };

    public sealed record Field(string Id, string Name, bool Edits, bool Long = false, bool Mono = false);

    public static IReadOnlyList<Field> Fields(string verb) => verb switch
    {
        "send" => [new("to", "To", true), new("cc", "Cc", true), new("bcc", "Bcc", true), new("subject", "Subject", true), new("body", "Message", true, true), new("attached", "Attached", false, true)],
        "event" or "change_event" => [new("title", "Name", true), new("start", "Starts", true), new("minutes", "Minutes", true), new("where", "Where", true), new("guests", "Guests", true), new("removes", "Takes off", false)],
        "delete_event" => [new("what", "", false, true), new("guests", "Guests", false)],
        "message" => [new("to", "To", false), new("text", "Message", true, true)],
        "unsend" => [new("to", "To", false), new("at", "Sent", false), new("text", "", false, true)],
        "control" => [new("what", "", false, true)],
        "press" => [new("text", "Typed", false, true)],
        "tool" => [new("action", "", false), new("details", "", false, true)],
        _ => [new("what", "", false, true), new("command", "Command", true, true, true)],
    };

    public static string? Longer(string text, int most, int wide)
    {
        var lines = text.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n');
        var rows = lines.Sum(l => Math.Max(1, (l.Sum(c => c >= 0x1100 ? 2 : 1) + wide - 1) / wide));
        return rows > most ? $"This is longer than what shows ({(lines.Length == 1 ? $"{text.Length} characters" : $"{lines.Length} lines")}). Scroll to read all of it." : null;
    }

    private static string Or(string text, string other) => text.Length > 0 ? text : other;
}
