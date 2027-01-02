using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json.Nodes;
using Interop.UIAutomationClient;
using Windows.Graphics;

namespace Eevee;

internal sealed class Hands(Action stopped)
{
    private delegate nint Hook(int code, nint what, nint data);
    [StructLayout(LayoutKind.Sequential)] private struct Mouse { public int X, Y; public uint Data, Flags, Time; public nuint Extra; }
    [StructLayout(LayoutKind.Sequential)] private struct Board { public ushort Key, Scan; public uint Flags, Time; public nuint Extra; }
    [StructLayout(LayoutKind.Explicit)] private struct Either { [FieldOffset(0)] public Mouse Mouse; [FieldOffset(0)] public Board Board; }
    [StructLayout(LayoutKind.Sequential)] private struct Input { public uint Type; public Either Is; }

    [DllImport("user32.dll", SetLastError = true)] private static extern uint SendInput(uint count, Input[] all, int size);
    [DllImport("user32.dll")] private static extern nint SetWindowsHookExW(int which, Hook hook, nint module, uint thread);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool UnhookWindowsHookEx(nint hook);
    [DllImport("user32.dll")] private static extern nint CallNextHookEx(nint hook, int code, nint what, nint data);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern nint GetModuleHandleW(string? name);
    [DllImport("user32.dll")] private static extern nint GetForegroundWindow();
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool SetForegroundWindow(nint window);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool ShowWindow(nint window, int how);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool IsIconic(nint window);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(nint window, out int id);
    [DllImport("user32.dll")] private static extern nint WindowFromPoint(PointInt32 at);
    [DllImport("user32.dll")] private static extern nint GetAncestor(nint window, uint which);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassNameW(nint window, StringBuilder text, int most);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextW(nint window, StringBuilder text, int most);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern nint FindWindowExW(nint parent, nint after, string? type, string? title);
    [DllImport("user32.dll")] private static extern int GetSystemMetrics(int which);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern short VkKeyScanExW(char c, nint layout);
    [DllImport("user32.dll")] private static extern nint GetKeyboardLayout(uint thread);
    [DllImport("user32.dll")] private static extern uint MapVirtualKeyW(uint code, uint how);
    [DllImport("kernel32.dll")] private static extern nint OpenProcess(uint rights, [MarshalAs(UnmanagedType.Bool)] bool inherit, int id);
    [DllImport("kernel32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool CloseHandle(nint handle);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)][return: MarshalAs(UnmanagedType.Bool)] private static extern bool QueryFullProcessImageNameW(nint process, uint how, StringBuilder name, ref int size);
    [DllImport("advapi32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool OpenProcessToken(nint process, uint rights, out nint token);
    [DllImport("advapi32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool GetTokenInformation(nint token, int what, out int value, int size, out int needs);

    public const nuint Ours = 0x45455645;
    private readonly List<nint> hooks = [];
    private static Hook? mouse, board;
    private string exe = "", name = "";
    private nint window;
    private Shot? shot;
    private bool stops, waits;
    private int begun;
    private (double Far, DateTime At, PointInt32 Was) strayed;
    private IUIAutomation? eyes;

    public bool Uses => exe.Length > 0;
    public string Name => name;

    public static string Exe(int id)
    {
        var held = OpenProcess(0x1000, false, id);
        if (held == 0) return "";
        try { var (said, size) = (new StringBuilder(1024), 1024); return QueryFullProcessImageNameW(held, 0, said, ref size) ? said.ToString() : ""; } finally { CloseHandle(held); }
    }

    public static bool Raised(int id)
    {
        var held = OpenProcess(0x1000, false, id);
        if (held == 0) return true;
        try
        {
            if (!OpenProcessToken(held, 8, out var token)) return true;
            try { return !GetTokenInformation(token, 20, out var raised, 4, out _) || raised != 0; } finally { CloseHandle(token); }
        }
        finally { CloseHandle(held); }
    }

    private static string Kind(nint w) { var type = new StringBuilder(64); _ = GetClassNameW(w, type, 64); return type.ToString(); }

    public static int Owner(nint w)
    {
        var type = Kind(w);
        _ = GetWindowThreadProcessId(w, out var id);
        if (type == "ApplicationFrameWindow") { id = 0; if (FindWindowExW(w, 0, "Windows.UI.Core.CoreWindow", null) is not 0 and var inside) _ = GetWindowThreadProcessId(inside, out id); }
        return id;
    }

    private bool Its(nint w) => Exe(Owner(w)) is { Length: > 0 } its && !HandRules.Console(Kind(w)) && its.Equals(exe, StringComparison.OrdinalIgnoreCase);
    private static string Title(nint w) { var said = new StringBuilder(300); _ = GetWindowTextW(w, said, 300); return said.ToString(); }

    public static string About(string path)
    {
        try { return path.Length == 0 ? "" : FileVersionInfo.GetVersionInfo(path).FileDescription ?? ""; } catch (Exception e) when (e is IOException or ArgumentException) { return ""; }
    }

    private static nint Open(string wanted, string? app = null) => Eyes.Windows(w => Title(w).Length > 0).FirstOrDefault(w =>
    {
        var path = Exe(Owner(w));
        return HandRules.Named(path, About(path), wanted) || app is not null && HandRules.Belongs(path, app);
    });

    private static (string Name, string Path)? Installed(string wanted)
    {
        if (Type.GetTypeFromProgID("Shell.Application") is not { } type || Activator.CreateInstance(type) is not { } shell) return null;
        try
        {
            dynamic all = ((dynamic)shell).NameSpace("shell:AppsFolder").Items();
            (string, string)? near = null;
            foreach (dynamic one in all)
            {
                string its = one.Name, path = one.Path;
                if (its.Equals(wanted, StringComparison.OrdinalIgnoreCase)) return (its, path);
                if (its.StartsWith(wanted, StringComparison.OrdinalIgnoreCase)) near ??= (its, path);
            }
            return near;
        }
        finally { Marshal.ReleaseComObject(shell); }
    }

    public static string Leaf(string path) { var last = path.Split('\\', '/')[^1]; return last.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? last[..^4] : last; }

    public async Task<string> Begin(string wanted)
    {
        End();
        var mine = begun;
        void Mine() { if (begun != mine) throw new SignInProblem("It was stopped."); }
        wanted = wanted.Trim();
        static SignInProblem No(string app) => new($"Eevee doesn't use {app}. It stays out of password apps, File Explorer, Windows Settings and terminals.");
        if (wanted.Length == 0 || wanted.Contains('\\') || wanted.Contains('/')) throw new SignInProblem($"There's no app called {wanted}.");
        if (HandRules.Blocked(wanted, wanted)) throw No(wanted);
        var found = Open(wanted);
        if (found == 0)
        {
            if (Installed(wanted) is not { } app) throw new SignInProblem($"There's no app called {wanted}.");
            if (HandRules.Blocked(Leaf(app.Path), app.Name) || HandRules.Blocked(app.Name, app.Name)) throw No(app.Name);
            if (app.Path.Contains("_crx_", StringComparison.OrdinalIgnoreCase)) throw new SignInProblem($"{app.Name} is a page in a browser. Use the browser for it.");
            found = Open(app.Name, app.Path);
            if (found == 0) Process.Start(new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"), $"shell:AppsFolder\\{app.Path}") { UseShellExecute = false })?.Dispose();
            for (var i = 0; i < 100 && found == 0; i++) { await Task.Delay(100); Mine(); found = Open(app.Name, app.Path); }
            if (found == 0) throw new SignInProblem($"{app.Name} didn't open a window.");
        }
        var id = Owner(found);
        var path = Exe(id);
        if (path.Length == 0 || HandRules.Console(Kind(found)) || HandRules.Blocked(Leaf(path), About(path)) || id == Environment.ProcessId) throw No(wanted);
        if (Raised(id) && !Raised(Environment.ProcessId)) throw new SignInProblem($"{wanted} runs as an administrator, so Windows keeps Eevee out of it.");
        (exe, name, window) = (path, About(path) is { Length: > 0 } said && !path.Contains("WindowsApps", StringComparison.OrdinalIgnoreCase) ? said : wanted, found);
        var came = await Front();
        Mine();
        if (!came) { End(); throw new SignInProblem($"{wanted} didn't come to the front."); }
        Watch();
        return name;
    }

    private async Task<bool> Front()
    {
        for (var i = 0; i < 12; i++)
        {
            if (Its(GetForegroundWindow())) return true;
            if (IsIconic(window)) ShowWindow(window, 9);
            if (!SetForegroundWindow(window)) { Send(new Mouse()); SetForegroundWindow(window); }
            await Task.Delay(120);
        }
        return Its(GetForegroundWindow());
    }

    public void End()
    {
        begun++;
        foreach (var h in hooks) UnhookWindowsHookEx(h);
        hooks.Clear();
        (exe, name, window, shot, stops, waits) = ("", "", 0, null, false, false);
    }

    private void Watch()
    {
        mouse = (code, what, data) =>
        {
            if (code >= 0 && Marshal.PtrToStructure<Mouse>(data) is var m && m.Extra != Ours) Felt(what == 0x0200 ? new PointInt32(m.X, m.Y) : null);
            return CallNextHookEx(0, code, what, data);
        };
        board = (code, what, data) =>
        {
            if (code >= 0 && what is 0x0100 or 0x0104 && (nuint)Marshal.ReadIntPtr(data, 16) != Ours)
            {
                var escape = Marshal.ReadInt32(data) == 0x1B;
                if (escape && Uses && !stops) { Stop(); return 1; }
                Felt(null);
            }
            return CallNextHookEx(0, code, what, data);
        };
        var module = GetModuleHandleW(null);
        hooks.Add(SetWindowsHookExW(14, mouse, module, 0));
        hooks.Add(SetWindowsHookExW(13, board, module, 0));
    }

    private void Felt(PointInt32? at)
    {
        if (!Uses || waits || stops) return;
        if (at is { } p)
        {
            var (now, far) = (DateTime.UtcNow, Math.Sqrt(Math.Pow(p.X - strayed.Was.X, 2) + Math.Pow(p.Y - strayed.Was.Y, 2)));
            strayed = (now - strayed.At < TimeSpan.FromSeconds(0.6) ? strayed.Far + far : 0, now, p);
            if (strayed.Far < 160) return;
        }
        Stop();
    }

    public void Stop() { if (!Uses || stops) return; stops = true; stopped(); }

    private void Living() { if (!Uses || stops) throw new OperationCanceledException(); }

    public async Task<Shot> See(IReadOnlyList<int>? region)
    {
        Living();
        waits = false;
        if (region is { Count: 4 } && shot is { } now && now.Place(region[0], region[1]) is { } a && now.Place(region[2], region[3]) is { } b)
            return await Eyes.Only(Its, new RectInt32(Math.Min(a.X, b.X), Math.Min(a.Y, b.Y), Math.Abs(b.X - a.X), Math.Abs(b.Y - a.Y)), now.Screen);
        return shot = await Eyes.Only(Its);
    }

    private static JsonObject No(string why) => new() { ["problem"] = why };
    private JsonObject Done() => stops ? new() { ["stopped"] = true } : new() { ["done"] = true };

    public async Task<JsonObject> Act(string action, JsonObject input, string? sure)
    {
        if (!Uses || stops) return new() { ["stopped"] = true };
        waits = false;
        if (!await Front()) return No("The app isn't in front.");
        return action switch { "key" => await Press(input, sure), "type" => await Write(input.Text("text"), sure), _ => await Point(action, input, sure) };
    }

    private async Task<JsonObject?> Answer(Verdict verdict, string? sure, PointInt32? at = null)
    {
        switch (verdict)
        {
            case Verdict.Go: return null;
            case Verdict.No no: return No(no.Why);
            case Verdict.Ask ask when sure == ask.Label: return null;
            case Verdict.Ask ask: waits = true; return new() { ["confirm"] = ask.Label, ["was"] = ask.Label };
            default:
                const string what = "something without a name";
                if (sure == what) return null;
                var near = "";
                if (at is { } p && shot is { } s) try { near = (await Eyes.Only(Its, new RectInt32(p.X - 130, p.Y - 70, 260, 140), s.Screen)).Image; } catch (SignInProblem) { }
                waits = true;
                return new() { ["unsure"] = true, ["was"] = what, ["image"] = near };
        }
    }

    private async Task<JsonObject> Point(string action, JsonObject input, string? sure)
    {
        if (shot is not { } now) return No("Take a screenshot first.");
        PointInt32? Place(string key) => input[key] is JsonArray { Count: 2 } c && c[0] is JsonValue x && c[1] is JsonValue y && x.TryGetValue<double>(out var px) && y.TryGetValue<double>(out var py) ? now.Place((int)px, (int)py) : null;
        if (Place("coordinate") is not { } to) return No("That isn't a place in the picture.");
        var from = action == "left_click_drag" ? Place("start_coordinate") : null;
        if (action == "left_click_drag" && from is null) return No("That isn't a place in the picture.");
        foreach (var p in new[] { from, to }.OfType<PointInt32>()) if (!Its(GetAncestor(WindowFromPoint(p), 2))) return No($"Another app is there. Only {name} can be used.");
        if (HandRules.Flags(input.Text("text")) is not { } with) return No("Those aren't modifier keys.");
        if (with.HasFlag(With.Win)) return No("On Windows, use ctrl.");
        if (action is not ("mouse_move" or "scroll" or "left_click" or "right_click" or "double_click" or "triple_click" or "left_click_drag")) return No($"Eevee can't do {action} here.");
        if (action is not ("mouse_move" or "scroll"))
        {
            var spot = from ?? to;
            if (await Answer(HandRules.Click(await Task.Run(() => At(spot)) with { Box = Asks(WindowFromPoint(spot)) }, Leaf(exe), action), sure, spot) is { } reply) return reply;
        }
        switch (action)
        {
            case "mouse_move": Move(to); break;
            case "scroll":
                Move(to);
                await Task.Delay(30);
                var n = Math.Clamp(input.Whole("scroll_amount") ?? 3, 1, 30) * 120;
                var way = input.Text("scroll_direction");
                Hold(with, true);
                Send(new Mouse { Data = unchecked((uint)(way is "down" or "left" or "" ? -n : n)), Flags = way is "left" or "right" ? 0x1000u : 0x0800u });
                Hold(with, false);
                break;
            case "left_click_drag":
                Move(from!.Value);
                await Task.Delay(80);
                Hold(with, true);
                Send(new Mouse { Flags = 2 });
                for (var i = 1; i <= 12 && !stops; i++) { Move(new PointInt32(from.Value.X + (to.X - from.Value.X) * i / 12, from.Value.Y + (to.Y - from.Value.Y) * i / 12)); await Task.Delay(16); }
                Send(new Mouse { Flags = 4 }, true);
                Hold(with, false);
                break;
            default:
                Move(to);
                await Task.Delay(60);
                if (!Its(GetAncestor(WindowFromPoint(to), 2))) return No($"Another app is there. Only {name} can be used.");
                Hold(with, true);
                var (down, up) = action == "right_click" ? (8u, 16u) : (2u, 4u);
                for (var i = 0; i < (action == "triple_click" ? 3 : action == "double_click" ? 2 : 1); i++) { Send(new Mouse { Flags = down }); Send(new Mouse { Flags = up }, true); await Task.Delay(40); }
                Hold(with, false);
                break;
        }
        await Task.Delay(120);
        return Done();
    }

    private async Task<JsonObject> Press(JsonObject input, string? sure)
    {
        var (text, times) = (input.Text("text"), Math.Clamp(input.Whole("repeat") ?? 1, 1, 50));
        if (HandRules.Key(text) is not { } key) return No($"There's no key called {text}.");
        if (await Answer(HandRules.Press(key.Name, key.With, await Task.Run(() => Focused(true)), Leaf(exe)), sure) is { } reply) return reply;
        var (code, with) = (key.Code, key.With);
        if (code == 0)
        {
            var c = key.Name[0];
            if (char.IsAsciiLetterUpper(c) || char.IsAsciiDigit(c)) code = c;
            else if (c == '+' && with.HasFlag(With.Ctrl)) code = 0xBB;
            else
            {
                var at = VkKeyScanExW(c, GetKeyboardLayout(GetWindowThreadProcessId(GetForegroundWindow(), out _)));
                if (at == -1 || (at >> 8 & 6) != 0 || (at >> 8 & 1) != 0 && with.HasFlag(With.Ctrl)) return No($"This keyboard has no key for {text} by itself. Use a menu or a button.");
                code = at & 0xFF;
                if ((at >> 8 & 1) != 0) with |= With.Shift;
            }
        }
        for (var i = 0; i < times && !stops && Its(GetForegroundWindow()); i++) { Hold(with, true); Tap((ushort)code); Hold(with, false); await Task.Delay(30); }
        await Task.Delay(80);
        return Done();
    }

    private async Task<JsonObject> Write(string text, string? sure)
    {
        var focus = await Task.Run(() => Focused(true));
        if (await Answer(HandRules.Type(focus, text.Contains('\n') || text.Contains('\r')), sure) is { } no) return no;
        if (text.Length > 5000) return No("That's too much to type at once.");
        text = text.Replace("\r\n", "\n").Replace('\r', '\n');
        if (text.Contains('\n') && focus is not null && await Answer(HandRules.Press("Return", With.None, focus, Leaf(exe)), sure) is { } reply) return reply;
        for (var i = 0; i < text.Length; i += 16)
        {
            if (stops) return new() { ["stopped"] = true };
            if (!Its(GetForegroundWindow()) || (await Task.Run(() => Focused()) is { } on ? on.Secret : focus is not null)) return No("The keyboard went somewhere else, so only part of it was typed.");
            var all = new List<Input>();
            foreach (var c in text[i..Math.Min(text.Length, i + 16)])
                foreach (var up in new[] { 0u, 2u })
                    all.Add(new Input { Type = 1, Is = new Either { Board = c == '\n' ? new Board { Key = 0x0D, Scan = 0x1C, Flags = up, Extra = Ours } : new Board { Scan = c, Flags = 4 | up, Extra = Ours } } });
            if (SendInput((uint)all.Count, [.. all], Marshal.SizeOf<Input>()) == 0) return No("Windows didn't let Eevee type there.");
            await Task.Delay(14);
        }
        await Task.Delay(80);
        return Done();
    }

    private void Send(Mouse m, bool always = false)
    {
        if (stops && !always) return;
        m.Extra = Ours;
        _ = SendInput(1, [new Input { Type = 0, Is = new Either { Mouse = m } }], Marshal.SizeOf<Input>());
    }

    private void Move(PointInt32 p)
    {
        var (x, y, w, h) = (GetSystemMetrics(76), GetSystemMetrics(77), GetSystemMetrics(78), GetSystemMetrics(79));
        Send(new Mouse { X = (int)Math.Ceiling((p.X - x) * 65536.0 / Math.Max(1, w)), Y = (int)Math.Ceiling((p.Y - y) * 65536.0 / Math.Max(1, h)), Flags = 1 | 0x8000 | 0x4000 });
    }

    private static readonly HashSet<ushort> Far = [0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x2E];

    private void Tap(ushort code) { Key(code, false); Key(code, true); }

    private void Key(ushort code, bool up)
    {
        if (stops && !up) return;
        _ = SendInput(1, [new Input { Type = 1, Is = new Either { Board = new Board { Key = code, Scan = (ushort)MapVirtualKeyW(code, 0), Flags = (up ? 2u : 0) | (Far.Contains(code) ? 1u : 0), Extra = Ours } } }], Marshal.SizeOf<Input>());
    }

    private void Hold(With with, bool down)
    {
        foreach (var (flag, code) in new[] { (With.Ctrl, (ushort)0x11), (With.Alt, (ushort)0x12), (With.Shift, (ushort)0x10) }) if (with.HasFlag(flag)) Key(code, !down);
    }

    private IUIAutomation Automation()
    {
        if (eyes is not null) return eyes;
        var made = (IUIAutomation)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("e22ad333-b25f-460c-83d0-0581107395c9"))!)!;
        if (made is IUIAutomation2 two) (two.ConnectionTimeout, two.TransactionTimeout) = (900, 900);
        return eyes = made;
    }

    private static readonly Dictionary<int, string> Roles = new() { [50000] = "Button", [50002] = "CheckBox", [50003] = "ComboBox", [50004] = "Edit", [50005] = "Hyperlink", [50007] = "ListItem", [50011] = "MenuItem", [50013] = "RadioButton", [50019] = "TabItem", [50024] = "TreeItem", [50030] = "Document", [50031] = "SplitButton", [50032] = "Window", [50033] = "Pane" };
    private static readonly HashSet<string> Controls = ["Button", "CheckBox", "Hyperlink", "MenuItem", "RadioButton", "TabItem", "SplitButton", "ListItem", "TreeItem"];

    private Control At(PointInt32 p)
    {
        try
        {
            var all = Automation();
            var e = all.ElementFromPoint(new tagPOINT { x = p.X, y = p.Y });
            if (e is null) return new Control();
            var thing = Read(all, e);
            var (walk, up) = (all.ControlViewWalker, e);
            for (var i = 0; i < 4 && !thing.Writes && !Controls.Contains(thing.Role); i++)
            {
                up = walk.GetParentElement(up);
                if (up is null) break;
                var outer = Read(all, up);
                if (outer.Role is "Window" or "Document" or "Pane") break;
                if (Controls.Contains(outer.Role)) return outer with { Label = $"{thing.Label} {outer.Label}".Trim() };
            }
            return thing;
        }
        catch (Exception e) when (e is COMException or InvalidCastException or TimeoutException) { return new Control(); }
    }

    private static bool Asks(nint w) => Kind(GetAncestor(w, 2)) == "#32770";

    private static bool OnPage(IUIAutomation all, IUIAutomationElement e)
    {
        try
        {
            var walk = all.ControlViewWalker;
            var up = walk.GetParentElement(e);
            for (var i = 0; i < 60; i++)
            {
                if (up is null) return false;
                if (up.CurrentControlType == 50030) return true;
                up = walk.GetParentElement(up);
            }
        }
        catch (Exception x) when (x is COMException or InvalidCastException or TimeoutException) { }
        return true;
    }

    private Control? Focused(bool whole = false)
    {
        for (var i = 0; i < 2; i++) try { var all = Automation(); if (all.GetFocusedElement() is { } e) return whole ? Read(all, e) with { Page = OnPage(all, e), Box = Asks(GetForegroundWindow()) } : Read(all, e); } catch (Exception e) when (e is COMException or InvalidCastException or TimeoutException) { }
        return null;
    }

    private static Control Read(IUIAutomation all, IUIAutomationElement e)
    {
        var words = new List<string?> { e.CurrentName, e.CurrentHelpText };
        if (words.All(string.IsNullOrWhiteSpace))
            try
            {
                var inside = e.FindAll(TreeScope.TreeScope_Children, all.CreateTrueCondition());
                for (var i = 0; i < Math.Min(4, inside?.Length ?? 0); i++) words.Add(inside!.GetElement(i).CurrentName);
            }
            catch (COMException) { }
        var label = string.Join(' ', words.Where(w => !string.IsNullOrWhiteSpace(w)));
        var role = Roles.GetValueOrDefault(e.CurrentControlType, "");
        return new(role, label.Length > 200 ? label[..200] : label, e.CurrentAutomationId ?? "", e.CurrentIsPassword != 0, role == "Edit" && (e.CurrentAutomationId ?? "").Contains("search", StringComparison.OrdinalIgnoreCase));
    }
}
