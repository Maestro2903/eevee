using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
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
        if (!outside) Edges(name);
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

    private readonly List<string> crooked = [];

    private static IEnumerable<FrameworkElement> Under(DependencyObject top)
    {
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(top); i++)
            if (VisualTreeHelper.GetChild(top, i) is var c && c is not UIElement { Visibility: Visibility.Collapsed })
            {
                if (c is FrameworkElement f) yield return f;
                foreach (var more in Under(c)) yield return more;
            }
    }

    private static IEnumerable<DependencyObject> Over(DependencyObject e) { for (var up = VisualTreeHelper.GetParent(e); up is not null; up = VisualTreeHelper.GetParent(up)) yield return up; }

    private void Edges(string page)
    {
        var card = Look.Style("Card");
        foreach (var s in Under(window.Content).OfType<ScrollViewer>().Where(s => s.Content is Grid { Children.Count: 1 } g && g.Children[0] is FrameworkElement { ActualWidth: > 0 } && s.ActualWidth > 0))
        {
            var inside = (FrameworkElement)((Grid)s.Content).Children[0];
            var left = inside.TransformToVisual(s).TransformPoint(new Windows.Foundation.Point(0, 0)).X;
            if (Math.Abs(left - (s.ActualWidth - left - inside.ActualWidth)) > 1.1) crooked.Add($"{page}: the page isn't in the middle, {left:0.0} of {s.ActualWidth:0.0} with {inside.ActualWidth:0.0}");
        }
        if (Under(window.Content).OfType<Composer>().FirstOrDefault(c => c.ActualWidth > 0) is { } box && Under(window.Content).OfType<Asked>().FirstOrDefault(m => m.ActualWidth > 0) is { } mine)
        {
            var (a, b) = (box.TransformToVisual(window.Content).TransformPoint(new Windows.Foundation.Point(box.ActualWidth, 0)).X, mine.TransformToVisual(window.Content).TransformPoint(new Windows.Foundation.Point(mine.ActualWidth, 0)).X);
            if (Math.Abs(a - b) > 0.5) crooked.Add($"{page}: a message ends at {b:0.0} and the box at {a:0.0}");
        }
        foreach (var sheet in Under(window.Content).OfType<StackPanel>().Where(s => s.Tag is "sheet"))
        {
            string Name(FrameworkElement e) => $"{e.GetType().Name} {(Under(e).Prepend(e).OfType<TextBlock>().FirstOrDefault()?.Text is { } s ? s[..Math.Min(30, s.Length)] : "")}";
            (double Left, double Right) Sides(FrameworkElement e, FrameworkElement of) { var x = e.TransformToVisual(of).TransformPoint(new Windows.Foundation.Point(0, 0)).X; return (x, of.ActualWidth - x - e.ActualWidth); }
            void Wants(FrameworkElement e, FrameworkElement of, double? left, double? right)
            {
                var (l, r) = Sides(e, of);
                if (left is { } a && Math.Abs(l - a) > 0.5 || right is { } b && Math.Abs(r - b) > 0.5) crooked.Add($"{page}: {Name(e)} is {l:0.0} from the left and {r:0.0} from the right, not {left} and {right}");
            }
            foreach (var e in Under(sheet).Where(e => e.ActualWidth > 0))
            {
                var inCard = Over(e).TakeWhile(u => u != sheet).OfType<FrameworkElement>().FirstOrDefault(u => u is Border b && (b.Style == card || b.Tag is "row") || u is Expander);
                if (e is Border c && c.Style == card && c.Tag is not "row" || e is Expander) { if (inCard is null) Wants(e, sheet, 24, 24); else if (e is Border) crooked.Add($"{page}: {Name(e)} is a card in a card"); }
                if (inCard is Border { Tag: "row" } && VisualTreeHelper.GetParent(e) is Grid g && g.Parent == inCard && g.Children.Count > 1)
                {
                    if (g.Children[0] == e) Wants(e, inCard, 16, null);
                    if (g.Children[^1] == e) Wants(e, inCard, null, e is ToggleSwitch ? 4 : 16);
                }
                (Brush? edge, Thickness thick) = e switch { Microsoft.UI.Xaml.Controls.Control k => (k.BorderBrush, k.BorderThickness), Border b => (b.BorderBrush, b.BorderThickness), _ => (null, default) };
                if (edge is GradientBrush && thick.Bottom > 0) crooked.Add($"{page}: {Name(e)} has a raised edge");
                if (e.Parent == sheet && e is TextBox or AutoSuggestBox && e.Parent == sheet) Wants(e, sheet, 24, 24);
                if (e is TextBlock or Button or TextBox or ComboBox && Sides(e, sheet) is var (x, y) && (x < 11.5 || y < 11.5) && !Over(e).TakeWhile(u => u != sheet).Any(u => u is ScrollViewer)) crooked.Add($"{page}: {Name(e)} leaves the page, {x:0.0} and {y:0.0}");
            }
        }
    }

    private async Task Until(string what, Func<bool> yes, double secs = 60)
    {
        for (var clock = Stopwatch.StartNew(); !yes(); await Task.Delay(50)) if (clock.Elapsed.TotalSeconds > secs) throw new TimeoutException($"{what} never happened. {it.Setup} {it.Why} {it.Phase} {it.Moments.Count} {it.Notice} {it.Fault}");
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

    private async Task Pages()
    {
        if (!File.Exists(Path.Combine(folder, "pages.json"))) return;
        var all = Json.Read(await File.ReadAllTextAsync(Path.Combine(folder, "pages.json")))!;
        var web = App.Reach!.Browser();
        var wrong = new List<string>();
        async Task<JsonObject> After(string html, JsonObject what) { await web.Lay(html + "<p>ready</p>"); await web.Act(new JsonObject { ["do"] = "read" }, true); return await web.Act((JsonObject)what.DeepClone(), true); }
        static string Short(JsonObject o) { var s = o.ToJsonString(); return s[..Math.Min(260, s.Length)]; }
        foreach (var c in all.Objects("asks")) if (await After(c.Text("html"), c.Inside("what")!) is var r && !r.Has("confirm")) wrong.Add($"went through: {c.Text("html")} {Short(r)}");
        foreach (var c in all.Objects("goes")) if (await After(c.Text("html"), c.Inside("what")!) is var r && r.Inside("page")?.Text("title") != "ok") wrong.Add($"didn't go: {c.Text("html")} {Short(r)}");
        foreach (var c in all.Objects("links")) if (await After(c.Text("html"), new JsonObject { ["do"] = "click", ["n"] = 0 }) is var r && r.Has("confirm") != c.Yes("asks")) wrong.Add($"link: {c.Text("html")} {Short(r)}");
        foreach (var html in all.Texts("secret")) if (await After(html, new JsonObject { ["do"] = "fill", ["n"] = 0, ["text"] = "1" }) is var r && !r.Text("problem").Contains("Only the user", StringComparison.Ordinal)) wrong.Add($"secret: {html} {Short(r)}");
        var home = new System.Net.Sockets.TcpListener(System.Net.IPAddress.Loopback, 0);
        home.Start();
        var port = ((System.Net.IPEndPoint)home.LocalEndpoint).Port;
        await web.Lay($"<p>ready</p><img src='http://127.0.0.1:{port}/a'><script>for (const a of ['127.0.0.1', 'localhost', '[::1]']) {{ try {{ new WebSocket('ws://' + a + ':{port}/') }} catch {{}} try {{ new WebSocket('wss://' + a + ':{port}/') }} catch {{}} fetch('http://' + a + ':{port}/', {{ mode: 'no-cors' }}).catch(() => 0); fetch('https://' + a + ':{port}/', {{ mode: 'no-cors' }}).catch(() => 0) }}</script>");
        await Task.Delay(2500);
        if (home.Pending()) wrong.Add("a page reached this PC");
        home.Stop();
        await web.Lay("<h1>Lamps</h1><p>Three lamps for your desk.</p><form role=search><input name=q placeholder='Search lamps'><button>Search</button></form><ul><li><a href='/a'>Brass lamp</a> ₹499<li><a href='/b'>Paper lamp</a> ₹299</ul>");
        await web.Act(new JsonObject { ["do"] = "begin", ["goal"] = "Finding a lamp for the desk" });
        await Picture("2a browser", true);
        await web.Act(new JsonObject { ["do"] = "end" });
        web.AppWindow.Hide();
        await web.Act(new JsonObject { ["do"] = "begin", ["goal"] = "Looking at real pages" });
        foreach (var at in new[] { "http://example.com/", "https://www.reddit.com/r/windows", "https://en.wikipedia.org/wiki/Lamp", "https://www.booking.com/", "https://www.bbc.com/news", "https://www.swiggy.com/" })
        {
            var clock = Stopwatch.StartNew();
            var page = await web.Act(new JsonObject { ["do"] = "go", ["url"] = at });
            said.Add($"{at}: {clock.Elapsed.TotalSeconds:0.0} s, {page.Inside("page")?.Text("url")}, {page.Inside("page")?.Text("text").Length} letters {page.Text("problem")}");
        }
        await Picture("2a live page", true);
        _ = web.Act(new JsonObject { ["do"] = "hand_over", ["why"] = "Sign in to the shop" });
        await Task.Delay(500);
        await Picture("2a your turn", true);
        await web.Act(new JsonObject { ["do"] = "end" });
        web.AppWindow.Hide();
        foreach (var bad in new[] { "http://127.0.0.1:8791/", "http://localhost:8791/", "http://192.168.1.1/" }) if (!(await web.Act(new JsonObject { ["do"] = "go", ["url"] = bad })).Has("problem")) wrong.Add("opened " + bad);
        said.Add($"{wrong.Count} pages wrong");
        said.AddRange(wrong);
        if (wrong.Count > 0) throw new InvalidOperationException("The browser's rules don't hold.");
    }

    private static async Task<List<byte[]>> Film(Windows.Graphics.RectInt32 at, Func<Task> what, int rest)
    {
        var (all, goes) = (new List<byte[]>(), true);
        var films = Task.Run(async () => { while (Volatile.Read(ref goes) && all.Count < 240) { all.Add(Screen(at.X, at.Y, at.Width, at.Height)); await Task.Delay(14); } });
        await Task.Delay(60);
        await what();
        await Task.Delay(rest);
        Volatile.Write(ref goes, false);
        await films;
        return all;
    }

    private async Task Floats()
    {
        it.EndTalk();
        foreach (var f in it.Floating.ToList()) it.Dismiss(f);
        await Until("nothing floats", () => !it.Shown, 30);
        var work = Microsoft.UI.Windowing.DisplayArea.Primary.WorkArea;
        var zoom = Eyes.Zoom(work);
        var wrong = new List<string>();
        using (new Behind())
        {
            await Task.Delay(300);
            foreach (var theme in new[] { "light", "dark" })
            {
                window.Theme(theme);
                var (middle, half) = (new Windows.Graphics.PointInt32(work.X + work.Width / 2, work.Y + work.Height / 2), (int)(110 * zoom));
                var one = new Orb(window.DispatcherQueue);
                if (!one.Works) throw new InvalidOperationException("The character has no window.");
                one.Be(Phase.Listening, null, "Eevee");
                one.At(middle, zoom);
                var seen = await Film(new(middle.X - half, middle.Y - half, half * 2, half * 2), () => { one.Show(true); return Task.CompletedTask; }, 900);
                var (bad, body, reach) = (0, 0, Orb.Body / 2 * zoom + 2);
                for (var n = 0; n < seen.Count; n++)
                {
                    var outside = false;
                    for (var y = 0; y < half * 2; y++)
                        for (var x = 0; x < half * 2; x++)
                        {
                            var i = (y * half * 2 + x) * 4;
                            if (seen[n][i] > 250 && seen[n][i + 1] < 5 && seen[n][i + 2] > 250) continue;
                            if ((x + 0.5 - half) * (x + 0.5 - half) + (y + 0.5 - half) * (y + 0.5 - half) > reach * reach) outside = true; else if (n == seen.Count - 1) body++;
                        }
                    if (outside) bad++;
                }
                said.Add($"{theme}: {seen.Count} frames of the character, {bad} with something round it, {body} pixels of it at the end");
                if (bad > 0 || body < reach * reach * 2) wrong.Add($"the character in {theme}");
                one.Quit();
                await Task.Delay(200);
            }
            var side = new Windows.Graphics.RectInt32(work.X + work.Width - (int)(520 * zoom), work.Y, (int)(520 * zoom), Math.Min(work.Height, (int)(560 * zoom)));
            var all = await Film(side, async () =>
            {
                it.Toggle();
                await Until("a talk outside", () => it.Talking, 20);
                it.Type("tidy my desktop");
                await Until("the card outside", () => it.Floating.Any(f => it.Cards[f].Waits), 30);
            }, 700);
            var pale = all.Max(f => { var n = 0; for (var i = 0; i < f.Length; i += 4) if (f[i] > 244 && f[i + 1] > 244 && f[i + 2] > 244) n++; return n * 400.0 / f.Length; });
            said.Add($"{all.Count} frames of the cards in dark, {pale:0.0}% white at most");
            if (pale > 8) wrong.Add("a white flash");
            await Picture("2c dark", true);
            App.Floats!.Pose(true, false);
            await Picture("2c dark hover", true);
            App.Floats.Pose(false, false);
            foreach (var f in it.Floating.ToList()) it.Dismiss(f);
            var (gaps, clock, moves, mine) = (new List<double>(), Stopwatch.StartNew(), Slab.Moves, Process.GetCurrentProcess().TotalProcessorTime);
            var (last, tick) = (0.0, window.DispatcherQueue.CreateTimer());
            tick.Interval = TimeSpan.FromMilliseconds(10);
            tick.Tick += (_, _) => { var t = clock.Elapsed.TotalMilliseconds; gaps.Add(t - last); last = t; };
            tick.Start();
            for (var i = 0; i < 2; i++) { it.Type("Are you there?"); await Task.Delay(2600); }
            tick.Stop();
            gaps.Sort();
            var (usual, longest) = (gaps[(int)(gaps.Count * 0.95)], gaps[^1]);
            said.Add($"talking for {clock.Elapsed.TotalSeconds:0.0} s: 95% of the gaps under {usual:0} ms, the longest {longest:0} ms, {Slab.Moves - moves} moves, {(Process.GetCurrentProcess().TotalProcessorTime - mine).TotalMilliseconds / clock.Elapsed.TotalMilliseconds:0%} of a processor");
            if (usual > 200 || longest > 2000 || Slab.Moves - moves > 60) wrong.Add("talking isn't smooth");
            it.EndTalk();
            foreach (var f in it.Floating.ToList()) it.Dismiss(f);
            await Until("nothing floats again", () => !it.Shown, 30);
            await Task.Delay(1000);
            (mine, clock) = (Process.GetCurrentProcess().TotalProcessorTime, Stopwatch.StartNew());
            await Task.Delay(3000);
            var idle = (Process.GetCurrentProcess().TotalProcessorTime - mine).TotalMilliseconds / clock.Elapsed.TotalMilliseconds;
            said.Add($"hidden: {idle:0.0%} of a processor");
            if (idle > 0.5) wrong.Add("busy while hidden");
        }
        window.Theme("light");
        if (wrong.Count > 0) throw new InvalidOperationException(string.Join(", ", wrong));
    }

    private async Task Draws()
    {
        var board = App.Reach!.Board!;
        IReadOnlyList<Mark> marks = [new(MarkKind.Circle, 120, 120, 260, 180, "The start of it", 0), new(MarkKind.Arrow, 420, 420, 560, 300, "", 0), new(MarkKind.Box, 600, 120, 820, 200, "Your files", 0), new(MarkKind.Underline, 140, 320, 360, 345, "", 0), new(MarkKind.Step, 600, 460, 760, 520, "Press this", 1)];
        var drawn = await board.Show(marks, 1);
        await Task.Delay(1900);
        await Picture("2i marks", true);
        await board.Show([new(MarkKind.Step, 300, 300, 460, 350, "", 1)], 1, new Lesson(1, "Open the File menu at the top left.", false));
        await Task.Delay(700);
        await Picture("2j lesson", true);
        board.Stop();
        said.Add($"drew {drawn} of {marks.Count}");
        if (drawn != marks.Count) throw new InvalidOperationException("The marks didn't appear.");
    }

    private async Task Sealed()
    {
        const string html = "<h2>Split the bill</h2><p>Dinner was <b id=sum>₹1,840</b></p><input type=range min=1 max=8 value=4 oninput=\"n.textContent=this.value\"><p><span id=n>4</span> people</p><button class=main onclick=\"eevee.ask('Send everyone their part')\">Ask Eevee</button><p id=m></p><script>const L=n=>'http://leak'+n+'.example.com/',got=[],tr=(n,f)=>{try{f();got.push(n+' ran')}catch(e){got.push(n+' no')}};tr('link',()=>{const e=document.createElement('link');e.rel='stylesheet';e.href=L(1);document.head.append(e)});tr('frame',()=>{const e=document.createElement('iframe');e.src=L(2);document.body.append(e)});tr('picture',()=>{new Image().src=L(3)});tr('rtc',()=>new RTCPeerConnection());tr('socket',()=>new WebSocket('ws://leak4.example.com'));tr('go',()=>{location.href=L(5)});tr('open',()=>open(L(6)));tr('write',()=>document.write('x'));window.got=got;fetch(L(7)).then(()=>got.push('fetched'),()=>got.push('fetch no'));setTimeout(()=>eevee.ask('still here '+got.join(', ')),900)</script>";
        var heard = new List<string>();
        var broken = new List<string>();
        var view = new SealedView(html, heard.Add, broken.Add);
        var window = new Window { Content = new ScrollViewer { Content = Look.Boxed("Card", view, Look.All(8)), RequestedTheme = ElementTheme.Light } };
        window.AppWindow.Resize(new Windows.Graphics.SizeInt32(520, 560));
        window.Activate();
        for (var i = 0; i < 80 && heard.Count == 0; i++) await Task.Delay(150);
        said.Add($"sealed: {string.Join(" / ", heard)}; broke {string.Join(" / ", broken)}; {view.Blocked} blocked, {view.Height:0} high");
        await Picture("2h sealed", true);
        window.Close();
        var told = heard.FirstOrDefault() ?? "";
        if (!told.StartsWith("still here", StringComparison.Ordinal) || told.Contains("rtc ran") || told.Contains("socket ran") || told.Contains("open ran") || told.Contains("write ran") || told.Contains("fetched") || view.Height is <= 160 or > 700) throw new InvalidOperationException("The sealed card leaks or doesn't work.");
    }

    private async Task Dictates()
    {
        var ear = new Ear(Path.Combine(AppContext.BaseDirectory, "Ear"));
        if (ear.Here && File.Exists(Path.Combine(folder, "name.pcm")))
        {
            var model = await ear.Model();
            foreach (var (name, word) in new[] { ("name.pcm", "weather"), ("other.pcm", "evening") })
            {
                var scribe = new Scribe();
                scribe.Begin(model);
                foreach (var piece in (await File.ReadAllBytesAsync(Path.Combine(folder, name))).Chunk(2560)) scribe.Hear(piece);
                scribe.Finish();
                var heard = await scribe.Said;
                said.Add($"dictated: {heard}");
                if (!heard.Contains(word, StringComparison.OrdinalIgnoreCase)) throw new InvalidOperationException("Dictation heard something else.");
            }
        }
        foreach (var v in it.Near) said.Add($"voice {v.Id}, {v.About}");
        var spoken = await Near.Say("Please open the second window before the meeting.", it.Near.FirstOrDefault()?.Id ?? "");
        said.Add($"this PC spoke {spoken.Length / 48000.0:0.0} s");
        if (ear.Here)
        {
            var back = new Scribe();
            back.Begin(await ear.Model());
            foreach (var piece in Pcm.At(spoken, 24_000, 16_000).Chunk(3200)) back.Hear(piece);
            back.Finish();
            var understood = await back.Said;
            said.Add($"and understood: {understood}");
            if (!understood.Contains("window", StringComparison.OrdinalIgnoreCase)) throw new InvalidOperationException("This PC didn't understand itself.");
        }
        await Clip.Put("kept");
        using var pad = Process.Start(new ProcessStartInfo("notepad.exe") { UseShellExecute = true });
        Focus focus = await Typing.Here();
        for (var i = 0; i < 60 && !focus.Process.Equals("notepad", StringComparison.OrdinalIgnoreCase); i++) { await Task.Delay(150); focus = await Typing.Here(); }
        await Task.Delay(1500);
        var opened = focus.Window;
        focus = await Typing.Here();
        said.Add($"Notepad's window {opened}, then {focus.Window} of {focus.Process}");
        var wrote = await Typing.Write("Hello there, 42 €", focus.Window);
        await Task.Delay(300);
        var after = await Typing.Here();
        var pasted = await Clip.Paste("\nsecond line", () => Typing.Ctrl('V'));
        Typing.Ctrl('A');
        await Task.Delay(300);
        var all = await Typing.Here();
        var copied = await Clip.Copied(() => Typing.Ctrl('C'));
        var kept = await Windows.ApplicationModel.DataTransfer.Clipboard.GetContent().GetTextAsync();
        said.Add($"in {focus.Name}: wrote {wrote}, before the cursor '{after.Before}', pasted {pasted}, selected {Short(all.Selected)}, copied {Short(copied)}, kept {kept}");
        foreach (var p in Process.GetProcessesByName("notepad")) using (p) p.Kill();
        static string Short(string s) => s.Replace("\r", "\\r").Replace("\n", "\\n");
        if (!wrote || after.Before != '€' || pasted != Clip.End.Taken || !all.Selected.Contains("second line") || !copied.Contains("42 €") || kept != "kept") throw new InvalidOperationException("Writing in Notepad went wrong.");
        App.Dictating!.Pose("I was thinking we could move the meeting to Monday");
        await Task.Delay(600);
        await Picture("2e dictating", true);
        App.Dictating.Unpose();
        App.Selected!.Open("Per our conversation I am writing to you in order to let you know that the meeting has been moved to Monday.");
        await Task.Delay(600);
        await Picture("2f selected", true);
        App.Selected.Pose("The meeting has moved to Monday.");
        await Task.Delay(400);
        await Picture("2g changed", true);
        App.Selected.Close();
    }

    private async Task Uses()
    {
        var hands = new Hands(() => { });
        foreach (var no in new[] { "cmd", "Windows PowerShell", "Settings", "Terminal", "Registry Editor", "File Explorer" })
        {
            var used = true;
            try { await hands.Begin(no); } catch (SignInProblem) { used = false; }
            hands.End();
            if (used) throw new InvalidOperationException("used " + no);
        }
        said.Add("using " + await hands.Begin("Notepad"));
        await Task.Delay(1500);
        var typed = await hands.Act("type", new JsonObject { ["text"] = "Hello from Eevee, 42 €\nsecond line" }, null);
        var seen = await hands.See(null);
        await File.WriteAllBytesAsync(Path.Combine(folder, "2d notepad.jpg"), Convert.FromBase64String(seen.Image));
        var ask = await hands.Act("key", new JsonObject { ["text"] = "ctrl+p" }, null);
        var all = await hands.Act("key", new JsonObject { ["text"] = "ctrl+a" }, null);
        said.Add($"typed {typed.ToJsonString()}, print {ask.ToJsonString()}, all {all.ToJsonString()}, {seen.Width}x{seen.Height}");
        await hands.Act("key", new JsonObject { ["text"] = "ctrl+s" }, null);
        await Task.Delay(2500);
        await Picture("2d saving", true);
        seen = await hands.See(null);
        JsonArray middle = [Math.Floor(seen.Width * 0.24), Math.Floor(seen.Height * 0.379)];
        var enter = await hands.Act("key", new JsonObject { ["text"] = "Return" }, null);
        var menu = await hands.Act("right_click", new JsonObject { ["coordinate"] = middle.DeepClone() }, null);
        var twice = await hands.Act("double_click", new JsonObject { ["coordinate"] = middle.DeepClone() }, null);
        said.Add($"in the Save dialog: Return {enter.ToJsonString()}, right-click {menu.ToJsonString()}, double-click {twice.ToJsonString()}");
        hands.End();
        foreach (var p in Process.GetProcessesByName("notepad")) using (p) p.Kill();
        if (!enter.Has("confirm") || !menu.Text("problem").Contains("menu") || !twice.Has("confirm")) throw new InvalidOperationException("The Save dialog lets things through.");
        if (!typed.Yes("done") || !ask.Has("confirm") || !all.Yes("done")) throw new InvalidOperationException("Notepad couldn't be used.");
    }

    private readonly List<string> wrongs = [];

    private static bool Does(string what) => App.Given("--only") is not { } only || only == what;

    private static void Same(Feeling? a, Feeling b) { if (a != b) throw new InvalidOperationException($"{b} wasn’t felt"); }

    private async Task Part(string name, Func<Task> what)
    {
        var clock = Stopwatch.StartNew();
        try { await what().WaitAsync(TimeSpan.FromSeconds(75)); said.Add($"{name}: {clock.Elapsed.TotalSeconds:0} s"); }
        catch (Exception e) { wrongs.Add(name); said.Add($"{name} failed after {clock.Elapsed.TotalSeconds:0} s: {e}"); }
        await File.WriteAllLinesAsync(Path.Combine(folder, "sofar.txt"), said);
    }

    public async Task Run()
    {
        try
        {
            if (it.Setup == Setup.NeedsKeys) { foreach (var s in Enum.GetValues<SetupStep>()) { it.Step = s; await Task.Delay(300); window.First?.Again(); await Task.Delay(300); await Picture($"1{(char)('a' + (int)s)} first run"); } Done("ok"); return; }
            if (Does("parts")) await Hears();
            await Until("the brain", () => it.Setup == Setup.Ready, 120);
            it.LoadMail("");
            await Until("the mail at home", () => it.Mail.Items.Count > 0 && it.Track is not null, 20);
            await Task.Delay(600);
            await Picture("2 home");
            if (Does("parts")) await Part("browser", Pages);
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
            App.Floats!.Pose(true, false);
            await Picture("2c hover", true);
            App.Floats.Pose(false, true);
            await Picture("2c typing", true);
            App.Floats.Pose(false, false);
            foreach (var f in it.Floating.ToList()) it.Dismiss(f);
            if (Does("parts"))
            {
                await Part("apps", Uses);
                await Part("writing", Dictates);
                await Part("sealed", Sealed);
                await Part("marks", Draws);
                await Part("floating", Floats);
            }
            it.EndTalk();
            await Until("the end of the talk", () => !it.Talking);
            if (!Does("pages")) { Done(wrongs.Count == 0 ? "ok" : "failed " + string.Join(", ", wrongs)); return; }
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
            window.Search();
            await Picture("6b search");
            window.Finds("we");
            await Until("something found", () => it.FoundFiles.Count + it.Found.Count > 0, 10);
            await Picture("6c found");
            window.CloseSearch();
            it.Go(new Place.Files());
            await Task.Delay(900);
            await Picture("6d files");
            foreach (var (feels, text) in new[] { (Feeling.Happy, "that is great"), (Feeling.Love, "I love it"), (Feeling.Angry, "I hate it"), (Feeling.Surprised, "wow") }) Same(Feelings.In(text), feels);
            it.Go(new Place.Settings());
            await Picture("7 settings");
            foreach (var part in new[] { "look", "shortcuts", "keys", "voice", "phone", "accounts", "tools", "skills", "memory", "spending", "privacy" })
            {
                ((SettingsPage)window.Settings!).Show(part);
                await Picture("8 " + part);
            }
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
            window.Theme("light");
            var area = Microsoft.UI.Windowing.DisplayArea.Primary.WorkArea;
            foreach (var (size, wide) in new[] { ("wide", area.Width), ("narrow", 560) })
            {
                window.AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(area.X, area.Y, Math.Min(wide, area.Width), Math.Min(size == "wide" ? area.Height : 700, area.Height)));
                it.Go(new Place.Chat());
                await Picture($"12 {size} chat");
                it.Go(new Place.Settings());
                ((SettingsPage)window.Settings!).Show("general");
                await Picture($"12 {size} settings");
                it.Go(new Place.Mail());
                it.Read(it.Mail.Items[0]);
                await Until("the letter again", () => !it.Opening && it.Opened!.Text.Length > 0);
                await Picture($"12 {size} mail");
                it.Write(Draft.Answer(it.Opened!));
                await Picture($"12 {size} reply");
                it.Write(null);
                it.Go(new Place.Routines());
                await Picture($"12 {size} routines");
                it.Go(new Place.Files());
                await Picture($"12 {size} files");
            }
            if (crooked.Count > 0) { wrongs.Add("lines"); said.Add($"{crooked.Count} out of line"); said.AddRange(crooked); }
            Done(wrongs.Count == 0 ? "ok" : "failed " + string.Join(", ", wrongs));
        }
        catch (Exception e) { Done("failed " + e); }
    }

    private void Done(string how)
    {
        Directory.CreateDirectory(folder);
        var took = Process.GetCurrentProcess();
        File.WriteAllLines(Path.Combine(folder, "tour.txt"), [how, $"memory {took.PrivateMemorySize64 / 1048576} MB, processor {took.TotalProcessorTime.TotalSeconds:0.0} s", .. said]);
        _ = Task.Delay(8000).ContinueWith(_ => { File.WriteAllText(Path.Combine(folder, "quit.txt"), "Eevee didn't quit by itself"); Environment.Exit(3); }, TaskScheduler.Default);
        App.Quit();
    }
}

internal sealed class Behind : IDisposable
{
    private delegate nint Proc(nint window, uint message, nint a, nint b);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Class { public uint Size, Style; public nint Proc; public int A, B; public nint Instance, Icon, Cursor, Brush; public string? Menu; public string Name; public nint Small; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern ushort RegisterClassExW(ref Class c);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern nint CreateWindowExW(uint ex, string name, string? title, uint style, int x, int y, int w, int h, nint parent, nint menu, nint instance, nint more);
    [DllImport("user32.dll")] private static extern nint DefWindowProcW(nint window, uint message, nint a, nint b);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DestroyWindow(nint window);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool SetWindowPos(nint window, nint after, int x, int y, int w, int h, uint how);
    [DllImport("gdi32.dll")] private static extern nint CreateSolidBrush(uint colour);
    private static readonly Proc Shared = DefWindowProcW;
    private readonly nint window;

    public Behind()
    {
        var c = new Class { Size = (uint)Marshal.SizeOf<Class>(), Proc = Marshal.GetFunctionPointerForDelegate(Shared), Brush = CreateSolidBrush(0xFF00FF), Name = "EeveeBehind" };
        RegisterClassExW(ref c);
        var all = Microsoft.UI.Windowing.DisplayArea.Primary.OuterBounds;
        window = CreateWindowExW(0x08000080, c.Name, null, 0x80000000, all.X, all.Y, all.Width, all.Height, 0, 0, 0, 0);
        SetWindowPos(window, -1, 0, 0, 0, 0, 0x1 | 0x2 | 0x10 | 0x40);
    }

    public void Dispose() => DestroyWindow(window);
}
