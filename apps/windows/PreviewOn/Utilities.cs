using Windows.ApplicationModel.DataTransfer;
using System.Drawing.Printing;

namespace PreviewOn;

public sealed partial class MainWindow
{
    private async Task Paste()
    {
        if (!Writable) return;
        var clipboard = Clipboard.GetContent();
        if (!clipboard.Contains(StandardDataFormats.Bitmap)) { Message("剪贴板中没有图片。"); return; }
        var reference = await clipboard.GetBitmapAsync();
        using var stream = await reference.OpenReadAsync();
        using var buffer = new MemoryStream();
        await stream.AsStreamForRead().CopyToAsync(buffer);
        Adopt([await Input.ClipboardImage(buffer.ToArray())], true);
    }

    private async Task Inspect()
    {
        var sheet = Current;
        var g = sheet.Geometry;
        var s = sheet.Size;
        var details = new TextBlock
        {
            TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true, LineHeight = 25,
            Text = $"{sheet.Source.Name}\n来源页码    {sheet.Page.Offset + 1} / {sheet.Source.Count}\n" +
                $"原始大小    {Bytes(sheet.Source.Length)}\n当前尺寸    {s.Width:0.##} × {s.Height:0.##} {(sheet.Source.IsPdf || sheet.Source.Blank ? "pt" : "px")}\n" +
            $"旋转角度    {sheet.Rotation * 90}°\n原有注解    {g.Annotations}\n新增标记    {sheet.Marks.Count(m => (m.Traits & Mark.Continuation) == 0)}\n" +
                $"文档状态    {sheet.Source.Restriction ?? "可编辑"}\n{sheet.Source.Path}"
        };
        await Ask("文档信息", details, "完成", "");
    }

    private async Task About()
    {
        var notices = Path.Combine(AppContext.BaseDirectory, "ThirdPartyNotices.zip");
        var version = typeof(MainWindow).Assembly.GetName().Version!.ToString(3);
        var choice = await Ask("PreviewOn", $"Windows 原生版  {version}\n\nWinUI 3  ·  PDFium  ·  Rust\n所有文档在本机处理。\n\n拖入文件或按 Ctrl+O 打开，Ctrl+I 插入文件。\nCtrl+S 另存 PDF 副本。\n\n普通裁剪和覆盖标记无法安全删除内容。\n手写签名只表示笔迹。", "完成", "", File.Exists(notices) ? "另存第三方声明" : "");
        if (choice == ContentDialogResult.Secondary) await Run(async () =>
        {
            var destination = await Destination("PreviewOn-ThirdPartyNotices", ".zip");
            if (destination != null) CopyWriter.Save(destination, await File.ReadAllBytesAsync(notices), Originals());
        });
    }

    private async Task AdjustImage()
    {
        if (!Writable || Current.Source.IsPdf || Current.Source.Blank) return;
        var sheet = Current;
        var style = sheet.Style;
        var preview = new Image { Width = 400, Height = 163, Stretch = Stretch.Uniform };
        var controls = new StackPanel { Spacing = 3, Width = 400 };
        controls.Children.Add(preview);
        Slider Add(string label, double value, double min, double max)
        {
            var row = Group();
            row.Children.Add(new TextBlock { Text = label, Width = 72, VerticalAlignment = VerticalAlignment.Center });
            var slider = new Slider { Width = 260, Minimum = min, Maximum = max, StepFrequency = .01, Value = value, IsThumbToolTipEnabled = false };
            var display = new TextBlock { Text = value.ToString("0.00"), Width = 55, TextAlignment = TextAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
            slider.ValueChanged += (_, _) => display.Text = slider.Value.ToString("0.00");
            AutomationProperties.SetName(slider, label);
            row.Children.Add(slider);
            row.Children.Add(display);
            controls.Children.Add(row);
            return slider;
        }
        var exposure = Add("曝光", style.Exposure, -4, 4);
        var light = Add("亮度", style.Brightness, -1, 1);
        var contrast = Add("对比度", style.Contrast, -1, 1);
        var saturation = Add("饱和度", style.Saturation, -1, 1);
        var warmth = Add("色温", style.Warmth, -1, 1);
        var sharpness = Add("锐化", style.Sharpness, 0, 2);
        var removal = Add("去背容差", style.Background, 0, 150);
        removal.StepFrequency = 1;
        bool swapped = (sheet.Page.Turns & 1) != 0;
        var x = new CheckBox { Content = "水平翻转", IsChecked = (swapped ? style.FlipY : style.FlipX) != 0 };
        var y = new CheckBox { Content = "垂直翻转", IsChecked = (swapped ? style.FlipX : style.FlipY) != 0 };
        var reset = new Button { Content = "还原" };
        controls.Children.Add(new StackPanel { Orientation = Orientation.Horizontal, Spacing = 14, Children = { x, y, reset } });
        Style Values() => new(exposure.Value, light.Value, contrast.Value, saturation.Value, warmth.Value, sharpness.Value,
            (byte)((swapped ? y : x).IsChecked == true ? 1 : 0), (byte)((swapped ? x : y).IsChecked == true ? 1 : 0),
            style.Bookmarked, (byte)removal.Value);
        int generation = 0;
        bool running = false, done = false;
        async void Refresh()
        {
            generation++;
            if (running) return;
            running = true;
            try
            {
                while (!done)
                {
                    var n = generation;
                    await Task.Delay(70);
                    if (done) return;
                    if (n != generation) continue;
                    var adjusted = sheet with { Style = Values() };
                    var frame = await Task.Run(() => Raster.Display(adjusted, 700));
                    if (done) return;
                    if (n == generation) { preview.Source = Bitmap(frame); break; }
                }
            }
            catch (Exception e) { Message(e.Message, true); }
            finally { running = false; }
        }
        Slider[] sliders = [exposure, light, contrast, saturation, warmth, sharpness, removal];
        foreach (var slider in sliders) slider.ValueChanged += (_, _) => Refresh();
        x.Click += (_, _) => Refresh();
        y.Click += (_, _) => Refresh();
        reset.Click += (_, _) => { foreach (var slider in sliders) slider.Value = 0; x.IsChecked = y.IsChecked = false; Refresh(); };
        Refresh();
        var result = await Ask("调整图片", controls, "应用");
        done = true;
        if (result == ContentDialogResult.Primary && ReferenceEquals(sheet, Current)) EditBook(k => k.SetStyle(current, Values()));
    }

    private async Task Print()
    {
        if (book == null || !Current.Source.CanPrint) return;
        var printers = await Task.Run(() => PrinterSettings.InstalledPrinters.Cast<string>().ToArray());
        if (printers.Length == 0) { Message("系统中没有可用的打印机。", true); return; }
        var printer = new ComboBox { Header = "打印机", ItemsSource = printers, Width = 350,
            SelectedIndex = Math.Max(0, Array.IndexOf(printers, new PrinterSettings().PrinterName)) };
        var range = new ComboBox { Header = "打印范围", Width = 350, ItemsSource = new[] { "全部页面", "所选页面", "当前页" }, SelectedIndex = 0 };
        var copies = new NumberBox { Header = "份数", Minimum = 1, Maximum = 99, Value = 1, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline };
        var options = new StackPanel { Spacing = 12, Children = { printer, range, copies } };
        if (await Ask("打印", options, "打印") != ContentDialogResult.Primary) return;
        Sheet[] pages = range.SelectedIndex switch { 1 => Selected.Select(i => book.Sheets[i]).ToArray(), 2 => [Current], _ => book.Sheets };
        var name = (string)printer.SelectedItem;
        var number = (short)Math.Clamp(copies.Value, 1, 99);
        if (name.Equals("Microsoft Print to PDF", StringComparison.OrdinalIgnoreCase))
        {
            if (!Writable) { Message("此文档不允许导出副本。", true); return; }
            var output = await Destination("打印副本", ".pdf");
            if (output == null) return;
            var originals = Originals();
            await Task.Run(() => CopyWriter.Save(output, PdfExport.Build(pages), originals));
            Message("已保存 PDF。");
            return;
        }
        await Task.Run(() =>
        {
            using var job = new PrintDocument { DocumentName = "PreviewOn", PrintController = new StandardPrintController() };
            job.PrinterSettings.PrinterName = name;
            job.PrinterSettings.Copies = number;
            job.DefaultPageSettings.Margins = new Margins(30, 30, 30, 30);
            int index = 0;
            job.QueryPageSettings += (_, e) => e.PageSettings.Landscape = pages[index].Size.Width > pages[index].Size.Height;
            job.PrintPage += (_, e) =>
            {
                using var bitmap = Raster.Render(pages[index++], 3300, true);
                var area = e.MarginBounds;
                double scale = Math.Min((double)area.Width / bitmap.Width, (double)area.Height / bitmap.Height);
                int w = (int)(bitmap.Width * scale), h = (int)(bitmap.Height * scale);
                e.Graphics!.DrawImage(bitmap, area.X + (area.Width - w) / 2, area.Y + (area.Height - h) / 2, w, h);
                e.HasMorePages = index < pages.Length;
            };
            job.Print();
        });
        Message("已提交打印任务。");
    }
}
