using System.Runtime.InteropServices;
using Interop.UIAutomationClient;

namespace Eevee;

internal sealed record Focus(nint Window, int Id, string Process, string Name, bool Secret, string Selected, char? Before);

internal static class Typing
{
    [StructLayout(LayoutKind.Sequential)] private struct Board { public ushort Key, Scan; public uint Flags, Time; public nuint Extra; private readonly ulong fill; }
    [StructLayout(LayoutKind.Sequential)] private struct Input { public uint Type; private readonly uint fill; public Board Board; }

    [DllImport("user32.dll", SetLastError = true)] private static extern uint SendInput(uint count, Input[] all, int size);
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] public static extern nint GetForegroundWindow();
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] public static extern bool SetForegroundWindow(nint window);
    [DllImport("user32.dll")] private static extern uint MapVirtualKeyW(uint code, uint how);

    private static Input Key(ushort key, bool up) => new() { Type = 1, Board = new Board { Key = key, Scan = (ushort)MapVirtualKeyW(key, 0), Flags = up ? 2u : 0, Extra = Hands.Ours } };
    private static Input Letter(char c, bool up) => new() { Type = 1, Board = new Board { Scan = c, Flags = 4 | (up ? 2u : 0), Extra = Hands.Ours } };

    public static async Task LetGo()
    {
        for (var i = 0; i < 60 && new[] { 0x10, 0x11, 0x12, 0x5B, 0x5C }.Any(k => GetAsyncKeyState(k) < 0); i++) await Task.Delay(25);
    }

    public static bool Ctrl(char letter)
    {
        var all = new[] { Key(0x11, false), Key(letter, false), Key(letter, true), Key(0x11, true) };
        return SendInput((uint)all.Length, all, Marshal.SizeOf<Input>()) == all.Length;
    }

    public static async Task<bool> Write(string text, nint window)
    {
        for (var i = 0; i < text.Length; i += 20)
        {
            if (GetForegroundWindow() != window) return false;
            var all = text[i..Math.Min(text.Length, i + 20)].SelectMany(c => new[] { Letter(c, false), Letter(c, true) }).ToArray();
            if (SendInput((uint)all.Length, all, Marshal.SizeOf<Input>()) != all.Length) return false;
            await Task.Delay(8);
        }
        return true;
    }

    public static Task<Focus> Here() => Task.Run(() =>
    {
        var window = GetForegroundWindow();
        var id = Hands.Owner(window);
        var path = Hands.Exe(id);
        var (process, about) = (Hands.Leaf(path), Hands.About(path));
        var focus = new Focus(window, id, process, about.Length > 0 ? about : process, false, "", null);
        try
        {
            var all = (IUIAutomation)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("e22ad333-b25f-460c-83d0-0581107395c9"))!)!;
            if (all is IUIAutomation2 two) (two.ConnectionTimeout, two.TransactionTimeout) = (600, 600);
            if (all.GetFocusedElement() is not { } e) return focus;
            focus = focus with { Secret = e.CurrentIsPassword != 0 };
            if (focus.Secret || e.GetCurrentPattern(10014) is not IUIAutomationTextPattern text) return focus;
            var picked = text.GetSelection();
            if (picked is null || picked.Length == 0) return focus;
            var range = picked.GetElement(0);
            var selected = range.GetText(200_000) ?? "";
            var before = range.Clone();
            before.MoveEndpointByRange(TextPatternRangeEndpoint.TextPatternRangeEndpoint_End, range, TextPatternRangeEndpoint.TextPatternRangeEndpoint_Start);
            char? last = before.MoveEndpointByUnit(TextPatternRangeEndpoint.TextPatternRangeEndpoint_Start, TextUnit.TextUnit_Character, -1) != 0 && before.GetText(2) is { Length: > 0 } s ? s[^1] : null;
            return focus with { Selected = selected, Before = last };
        }
        catch (Exception e) when (e is COMException or InvalidCastException or TimeoutException or ArgumentException or UnauthorizedAccessException) { return focus; }
    });
}
