using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace Eevee;

internal sealed class Tour(Assistant it, MainWindow window, string folder)
{
    private readonly List<string> said = [];

    private async Task Picture(string name, bool outside = false)
    {
        await Task.Delay(700);
        Directory.CreateDirectory(folder);
        var (x, y, w, h) = (window.AppWindow.Position.X, window.AppWindow.Position.Y, window.AppWindow.Size.Width, window.AppWindow.Size.Height);
        if (outside) { var all = Microsoft.UI.Windowing.DisplayArea.Primary.OuterBounds; (x, y, w, h) = (all.X, all.Y, all.Width, all.Height); } else window.Front();
        var pixels = Screen(x, y, w, h);
        using var to = new InMemoryRandomAccessStream();
        var made = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, to);
        made.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, (uint)w, (uint)h, 96, 96, pixels);
        await made.FlushAsync();
        to.Seek(0);
        using (var file = File.Create(Path.Combine(folder, name + ".png"))) await to.AsStreamForRead().CopyToAsync(file);
        said.Add($"{name} {w}x{h}");
    }

    [DllImport("user32.dll")] private static extern nint GetDC(nint window);
    [DllImport("user32.dll")] private static extern int ReleaseDC(nint window, nint dc);
    [DllImport("gdi32.dll")] private static extern nint CreateCompatibleDC(nint dc);
    [DllImport("gdi32.dll")] private static extern nint CreateCompatibleBitmap(nint dc, int w, int h);
    [DllImport("gdi32.dll")] private static extern nint SelectObject(nint dc, nint what);
    [DllImport("gdi32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool BitBlt(nint to, int x, int y, int w, int h, nint from, int fx, int fy, uint how);
    [DllImport("gdi32.dll")] private static extern int GetDIBits(nint dc, nint bitmap, uint first, uint lines, byte[] bits, int[] header, uint use);
    [DllImport("gdi32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DeleteObject(nint what);
    [DllImport("gdi32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DeleteDC(nint dc);

    private static byte[] Screen(int x, int y, int w, int h)
    {
        var screen = GetDC(0);
        var (dc, bitmap) = (CreateCompatibleDC(screen), CreateCompatibleBitmap(screen, w, h));
        var old = SelectObject(dc, bitmap);
        BitBlt(dc, 0, 0, w, h, screen, x, y, 0x00CC0020 | 0x40000000);
        SelectObject(dc, old);
        var bits = new byte[w * h * 4];
        _ = GetDIBits(dc, bitmap, 0, (uint)h, bits, [40, w, -h, 1 | 32 << 16, 0, 0, 0, 0, 0, 0], 0);
        DeleteObject(bitmap);
        DeleteDC(dc);
        _ = ReleaseDC(0, screen);
        return bits;
    }

    private async Task Until(string what, Func<bool> yes, double secs = 60)
    {
        for (var clock = Stopwatch.StartNew(); !yes(); await Task.Delay(50)) if (clock.Elapsed.TotalSeconds > secs) throw new TimeoutException($"{what} never happened. {it.Setup} {it.Why} {it.Phase} {it.Moments.Count} {it.Notice}");
    }

    private async Task Hears()
    {
        foreach (var (file, calls) in new[] { ("name.pcm", true), ("other.pcm", false) })
        {
            var path = Path.Combine(folder, file);
            var ear = new Ear(Path.Combine(AppContext.BaseDirectory, "Ear"));
            if (!File.Exists(path)) { said.Add($"no {file}"); continue; }
            if (!ear.Here) throw new FileNotFoundException("The ear isn't in the app.");
            var called = Call.No;
            ear.Called += c => called = c;
            var clock = Stopwatch.StartNew();
            await ear.Start();
            var ready = clock.Elapsed.TotalSeconds;
            var sound = (await File.ReadAllBytesAsync(path)).Concat(new byte[96_000]).ToArray();
            for (var i = 0; i < sound.Length; i += 3200) { ear.Hear(sound[i..Math.Min(i + 3200, sound.Length)]); await Task.Delay(20); }
            for (var i = 0; i < 40 && calls && called == Call.No; i++) await Task.Delay(50);
            ear.Stop();
            said.Add($"{file}: {called}, its ear was ready in {ready:0.0} s");
            if (calls != (called != Call.No)) throw new InvalidOperationException($"{file}: {called}");
        }
    }

    public async Task Run()
    {
        try
        {
            if (it.Setup == Setup.NeedsKeys) { await Picture("1 first run"); Done("ok"); return; }
            await Hears();
            await Until("the brain", () => it.Setup == Setup.Ready, 120);
            await Picture("2 home");
            it.Toggle();
            await Until("a talk", () => it.Talking);
            it.Type("Are you there?");
            await Until("a spoken answer", () => it.Moments.Any(m => m.What is What.Eevee) && it.Phase is Phase.Speaking or Phase.Listening);
            await Picture("2b talking");
            it.WentOut();
            window.AppWindow.Hide();
            it.Type("tidy my desktop");
            await Until("the card outside", () => it.Floating.Any(f => it.Cards[f].Waits));
            await Picture("2c floating", true);
            foreach (var f in it.Floating.ToList()) it.Dismiss(f);
            it.EndTalk();
            await Until("the end of the talk", () => !it.Talking);
            window.Front();
            it.NewChat();
            it.Type("What's the weather in Tokyo?");
            await Until("an answer", () => it.Moments.Any(m => m.What is What.Eevee e && e.Text.Contains("nine degrees", StringComparison.Ordinal)));
            await Until("the end", () => it.Phase is Phase.Asleep or Phase.Listening);
            it.NewChat();
            await Until("the chat in the list", () => it.Talks.Count > 0);
            it.Type("compare the two phones");
            await Until("the comparison", () => it.Cards.Values.Any(c => c.Kind == "show"));
            await Until("the end", () => it.Phase == Phase.Asleep || it.Phase == Phase.Listening);
            await Picture("3 comparison");
            it.Type("tidy my desktop");
            await Until("the card", () => it.Cards.Values.Any(c => c.Waits));
            await Picture("4 approval");
            var card = it.Cards.Values.First(c => c.Waits);
            it.Approve(card.Id, card.Data.Inside("fields")!.ToDictionary(f => f.Key, f => f.Value!.ToString()));
            await Until("the command", () => it.Cards[card.Id].Data.Text("note") == "tidy-42");
            await Picture("5 done");
            window.Chat.Box.OpenPicker();
            await Task.Delay(900);
            await Picture("6 model");
            window.Chat.Box.Picker.Hide();
            it.Go(new Place.Settings());
            await Picture("7 settings");
            ((SettingsPage)window.Settings!).Scroll.ChangeView(null, 620, null, true);
            await Picture("8 keys");
            ((SettingsPage)window.Settings!).Scroll.ChangeView(null, 1500, null, true);
            await Picture("8b voice and phone");
            ((SettingsPage)window.Settings!).Scroll.ChangeView(null, 1900, null, true);
            await Picture("8c accounts");
            ((SettingsPage)window.Settings!).Scroll.ChangeView(null, 5000, null, true);
            await Picture("9 usage");
            it.Go(new Place.Mail());
            await Until("the letters", () => it.Mail.Items.Count > 0);
            it.Read(it.Mail.Items[0]);
            await Until("the letter", () => !it.Opening && it.Opened!.Text.Length > 0);
            await Picture("9b mail");
            it.Write(Draft.Answer(it.Opened!));
            await Picture("9c reply");
            it.Write(null);
            it.Go(new Place.Music());
            await Until("the song", () => it.Track is not null);
            await Until("the playlists", () => it.Playlists.Count > 0);
            await Picture("9d music");
            it.Go(new Place.Routines());
            it.Save(Routine.Ideas[0]);
            await Until("the routine", () => it.Routines.Count > 0);
            await Picture("9e routines");
            it.Edit(it.Routines[0]);
            await Picture("9f editing");
            it.Edit(null);
            window.Theme("dark");
            it.Go(new Place.Chat());
            await Picture("10 dark");
            it.Go(new Place.Settings());
            await Picture("11 dark settings");
            Done("ok");
        }
        catch (Exception e) { Done("failed " + e); }
    }

    private void Done(string how)
    {
        Directory.CreateDirectory(folder);
        var took = Process.GetCurrentProcess();
        File.WriteAllLines(Path.Combine(folder, "tour.txt"), [how, $"memory {took.PrivateMemorySize64 / 1048576} MB, processor {took.TotalProcessorTime.TotalSeconds:0.0} s", .. said]);
        window.Close();
    }
}
