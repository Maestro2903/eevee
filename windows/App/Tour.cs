using System.Diagnostics;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace Eevee;

internal sealed class Tour(Assistant it, MainWindow window, string folder)
{
    private readonly List<string> said = [];

    private async Task Picture(string name)
    {
        await Task.Delay(700);
        Directory.CreateDirectory(folder);
        var drawn = new RenderTargetBitmap();
        await drawn.RenderAsync(window.Root);
        var pixels = (await drawn.GetPixelsAsync()).ToArray();
        using var to = new InMemoryRandomAccessStream();
        var made = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, to);
        made.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, (uint)drawn.PixelWidth, (uint)drawn.PixelHeight, 96, 96, pixels);
        await made.FlushAsync();
        to.Seek(0);
        using (var file = File.Create(Path.Combine(folder, name + ".png"))) await to.AsStreamForRead().CopyToAsync(file);
        said.Add($"{name} {drawn.PixelWidth}x{drawn.PixelHeight}");
    }

    private async Task Until(string what, Func<bool> yes, double secs = 60)
    {
        for (var clock = Stopwatch.StartNew(); !yes(); await Task.Delay(50)) if (clock.Elapsed.TotalSeconds > secs) throw new TimeoutException($"{what} never happened. {it.Setup} {it.Why} {it.Phase} {it.Moments.Count} {it.Notice}");
    }

    public async Task Run()
    {
        try
        {
            if (it.Setup == Setup.NeedsKeys) { await Picture("1 first run"); Done("ok"); return; }
            await Until("the brain", () => it.Setup == Setup.Ready, 120);
            await Picture("2 home");
            it.Type("What's the weather in Tokyo?");
            await Until("an answer", () => it.Moments.Any(m => m.What is What.Eevee e && e.Text.Contains("nine degrees", StringComparison.Ordinal)));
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
            ((SettingsPage)window.Settings!).Scroll.ChangeView(null, 5000, null, true);
            await Picture("9 usage");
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
