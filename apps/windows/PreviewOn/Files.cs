using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Microsoft.Windows.Storage.Pickers;

namespace PreviewOn;

public sealed partial class MainWindow
{
    private byte[]? review;

    private async Task Pick(bool insert)
    {
        if (insert && !Writable) return;
        try
        {
            var picker = new FileOpenPicker(AppWindow.Id);
            foreach (var ext in FileFormats.Extensions) picker.FileTypeFilter.Add(ext);
            var files = await picker.PickMultipleFilesAsync();
            if (files?.Count > 0) await OpenPaths(files.Select(f => f.Path).ToArray(), insert);
        }
        catch (Exception e) { Message(e.Message, true); }
    }

    private async Task OpenPaths(string[] files, bool insert)
    {
        await Run(async () =>
        {
            if (!insert && !await CanReplace()) return;
            var inputs = new List<Input>();
            try
            {
                foreach (var file in files)
                {
                    string? password = null;
                    while (true)
                    {
                        try
                        {
                            inputs.Add(await Task.Run(() => Input.Open(file, password)));
                            break;
                        }
                        catch (PasswordRequired e)
                        {
                            var field = new PasswordBox { PlaceholderText = "PDF 密码", MinWidth = 300 };
                            if (await Ask(e.Message, field, "打开") != ContentDialogResult.Primary) return;
                            password = field.Password;
                        }
                    }
                }
                Adopt(inputs.ToArray(), insert);
                inputs.Clear();
            }
            finally { foreach (var input in inputs) input.Dispose(); }
        });
    }

    private void Adopt(Input[] inputs, bool insert)
    {
        if (insert && book != null)
        {
            int focus = book.Insert(Selected.Max() + 1, inputs);
            Reload(focus);
        }
        else
        {
            var next = new Book(inputs);
            StopSlideShow();
            CancelWork();
            book?.Dispose();
            book = next;
            current = 0;
            Notice.IsOpen = false;
            Search.Text = "";
            SideMode.SelectedIndex = 0;
            mode = Reading.Continuous;
            fit = Fit.Width;
            ResetHistory();
            MarkupBar.Visibility = Collapsed;
            SetTool(Tool.Select);
            Reload(0);
            if (book.Restriction != null) Message(book.Restriction);
        }
    }

    private bool AcceptDrop(DragEventArgs args)
    {
        // Internal thumbnail moves are handled by the ListView. External files always open.
        if (!args.DataView.Contains(StandardDataFormats.StorageItems)) return false;
        args.Handled = true;
        bool accept = !busy && !closed && !inDialog;
        args.AcceptedOperation = accept ? DataPackageOperation.Copy : DataPackageOperation.None;
        return accept;
    }

    private void OnDragOver(object sender, DragEventArgs args)
    {
        if (AcceptDrop(args)) args.DragUIOverride.Caption = "打开文件";
    }

    private async void OnDrop(object sender, DragEventArgs args)
    {
        if (!AcceptDrop(args)) return;
        var deferral = args.GetDeferral();
        string[] paths;
        try
        {
            var items = await args.DataView.GetStorageItemsAsync();
            paths = items.OfType<StorageFile>().Select(f => f.Path).ToArray();
        }
        catch (Exception e) { Message(e.Message, true); return; }
        finally { deferral.Complete(); }
        await OpenDroppedFiles(paths);
    }

    private Task OpenDroppedFiles(string[] paths)
    {
        var files = paths.Where(FileFormats.CanPreview).ToArray();
        if (files.Length > 0) return OpenPaths(files, insert: false);
        Message("请拖入支持的 PDF 或图片文件。", true);
        return Task.CompletedTask;
    }

    private static string[] Originals() => App.Windows.SelectMany(w => w.book?.Paths ?? []).ToArray();

    private async Task<string?> Destination(string name, string extension)
    {
        var picker = new FileSavePicker(AppWindow.Id) { SuggestedFileName = name, DefaultFileExtension = extension };
        picker.FileTypeChoices.Add(extension[1..].ToUpperInvariant(), [extension]);
        var file = await picker.PickSaveFileAsync();
        if (file == null) return null;
        if (!file.Path.EndsWith(extension, StringComparison.OrdinalIgnoreCase))
            throw new IOException($"请使用 {extension} 扩展名。");
        CopyWriter.Validate(file.Path, Originals());
        return file.Path;
    }

    private async Task<bool> SavePdf(bool selected)
    {
        if (book == null || !Writable) return false;
        var sheets = selected ? Selected.Select(i => book.Sheets[i]).ToArray() : book.Sheets;
        var revision = book.State.Revision;
        var stem = Path.GetFileNameWithoutExtension(book.Name);
        var file = await Destination(stem + (selected ? " - 选页" : " - 副本"), ".pdf");
        if (file == null) return false;
        var data = (!selected ? review : null) ?? await Task.Run(() => PdfExport.Build(sheets));
        var originals = Originals();
        await Task.Run(() => CopyWriter.Save(file, data, originals));
        if (!selected)
        {
            book.Kernel.MarkSaved(revision);
            book.Refresh();
        }
        Message($"已保存 {Path.GetFileName(file)}  ·  {Bytes(data.Length)}");
        return true;
    }

    private static string Bytes(long n) => n < 1048576 ? $"{n / 1024d:N1} KB" : $"{n / 1048576d:N2} MB";

    private async Task ReviewPdf()
    {
        if (book == null || !Writable) return;
        var sheets = book.Sheets;
        var pairs = await Task.Run(() => Book.Review(sheets));
        var data = review ?? await Task.Run(() => PdfExport.Build(sheets));
        if (data.Length <= 64 * 1024 * 1024) review = data;
        var cropped = sheets.Count(s => s.Page.Crop != Box.Full);
        var panel = new StackPanel { Spacing = 12, MinWidth = 340 };
        panel.Children.Add(new TextBlock { Text = $"{Bytes(data.Length)}   ·   {sheets.Length} 页",
            FontSize = 25, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
        var marks = sheets.Sum(s => s.Marks.Count(m => (m.Traits & Mark.Continuation) == 0));
        panel.Children.Add(new TextBlock { Text = $"{marks} 个标记    {cropped} 页裁剪    {pairs.Length} 页重复来源" });
        if (pairs.Length > 0) panel.Children.Add(new TextBlock { TextWrapping = TextWrapping.Wrap,
            Text = string.Join("\n", pairs.Take(8).Select(p => $"第 {p.Again + 1} 页与第 {p.First + 1} 页来自同一页")) });
        panel.Children.Add(new TextBlock { TextWrapping = TextWrapping.Wrap, MaxWidth = 370,
            Text = "裁剪只改变可见区域，无法删除敏感内容。重新组页可能影响原有目录、链接和元数据。请核对导出副本。" });
        var choice = await Ask("导出前检查", panel, "保存 PDF 副本", "返回", pairs.Length > 0 ? "查看重复页" : "");
        if (choice == ContentDialogResult.Primary) await SavePdf(false);
        if (choice == ContentDialogResult.Secondary && pairs.Length > 0) Navigate((int)pairs[0].Again);
    }

    private async Task SaveImage()
    {
        var sheet = Current;
        if (!sheet.Source.CanCopy || !Writable) return;
        var size = sheet.Size;
        var edge = new NumberBox { Header = "长边（像素）", Value = Math.Min(6000, Math.Max(size.Width, size.Height) *
            (sheet.Source.IsPdf ? 2 : 1)), Minimum = 1, Maximum = 32767, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline };
        var format = new ComboBox { Header = "格式", ItemsSource = new[] { "PNG", "JPEG" }, SelectedIndex = 0, MinWidth = 320 };
        var quality = new Slider { Header = "JPEG 质量", Minimum = 20, Maximum = 100, Value = 90, IsEnabled = false };
        var dimensions = new TextBlock();
        void Report()
        {
            try
            {
                var d = Raster.Dimensions(size, (int)edge.Value);
                dimensions.Text = $"{d.Width} × {d.Height} 像素";
            }
            catch (Exception e) { dimensions.Text = e.Message; }
        }
        edge.ValueChanged += (_, _) => Report();
        format.SelectionChanged += (_, _) => quality.IsEnabled = format.SelectedIndex == 1;
        Report();
        var options = new StackPanel { Spacing = 10, Children = { format, edge, dimensions, quality } };
        if (await Ask("导出当前页为图片", options, "另存为") != ContentDialogResult.Primary) return;
        bool jpeg = format.SelectedIndex == 1;
        var length = (int)edge.Value;
        var q = (int)quality.Value;
        var file = await Destination($"{Path.GetFileNameWithoutExtension(book!.Name)} - 第 {current + 1} 页", jpeg ? ".jpg" : ".png");
        if (file == null) return;
        var data = await Task.Run(() => Raster.Encode(sheet, length, jpeg, q));
        var originals = Originals();
        await Task.Run(() => CopyWriter.Save(file, data, originals));
        Message($"已导出 {Path.GetFileName(file)}  ·  {Bytes(data.Length)}");
    }
}
