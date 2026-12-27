using PreviewOn.Kernel;
using PreviewOn.Core;

static void Expect(bool condition, string message)
{
    if (!condition) throw new Exception(message);
}

static void Error(int code, Action operation)
{
    try { operation(); }
    catch (KernelException e) when (e.Code == code) { return; }
    throw new Exception($"Expected kernel error {code}");
}

foreach (var suffix in new[] { "pdf", "jpg", "jpeg", "png", "gif", "tif", "tiff", "bmp", "webp", "avif", "heic" })
    Expect(FileFormats.CanPreview(@"C:\中文 带空格\My.Photo." + suffix.ToUpperInvariant()), suffix);
foreach (var candidate in new[] { "", "relative.pdf", @"C:\photo.jpg.exe", @"C:\file.pdf.lnk", @"C:\photo.gif\", "https://example.org/a.jpg" })
    Expect(!FileFormats.CanPreview(candidate), $"Invalid preview target {candidate}");
Console.WriteLine("Picker and Explorer file filters passed");

using (var k = new Session([new Source(1, 4)]))
{
    int rows = 0;
    foreach (var row in File.ReadLines(Path.Combine(AppContext.BaseDirectory, "page-edits.tsv")))
    {
        if (row.StartsWith('#') || row.Length == 0) continue;
        var cells = row.Split('\t');
        var focus = k.Apply(Enum.Parse<Edit>(cells[0], true), int.Parse(cells[1]), int.Parse(cells[2]));
        var pages = k.Pages();
        Expect(focus.ToString() == cells[3] && k.State.Revision.ToString() == cells[4] &&
            string.Join(',', pages.Select(p => p.Id)) == cells[5] &&
            string.Join(',', pages.Select(p => p.Turns)) == cells[6], row);
        rows++;
    }
    Expect(rows == 15, "Incomplete contract");
    Console.WriteLine($"{rows} shared editing steps passed");
    k.Batch(Edit.Remove, [0]);
    Error(-6, () => k.Apply(Edit.Remove));
    k.Insert(1, [new Source(2, 2)]);
    k.Batch(Edit.Right, [0, 2]);
    Expect(k.Pages()[2].Turns == 1, "batch rotation");
    k.Apply(Edit.Undo);
    var saved = k.State.Revision;
    k.MarkSaved(saved);
    Expect(k.State.Dirty == 0 && k.Retains(2), "saved and retained");
    k.SetStyle(0, new Style { Brightness = 0.2, Bookmarked = 1 });
    Error(-11, () => k.MarkSaved(saved));
    var box = new Box(.1, .1, .6, .4);
    k.Splice(0, 0, 0, new Mark(Kind.Text, box, 0x123456, Text: "湖岸"),
        new Mark(Kind.Signature, box, 0, Points: [new(.1, .1), new(.5, .4)]),
        new Mark(Kind.Signature, box, 0, Points: [new(.2, .1), new(.5, .3)], Traits: Mark.Continuation));
    var layer = k.Layer(0);
    Expect(layer.Style.Bookmarked == 1 && layer.Marks[0].Text == "湖岸" && layer.Marks[2].Points![1].Y == .3, "marks");
    k.Highlight(0, [box]);
    Expect(k.Highlights(0).Single() == box, "legacy highlights");
    k.Crop(0, box);
    Expect(k.Pages()[0].Crop == box, "crop");
    Expect(Session.Review([new(1, 0), new(2, 0), new(1, 0)]).Single() == new Reuse(0, 2), "reuse");
    byte[] pixels = [255, 255, 255, 255];
    Session.Adjust(pixels, 1, 1, new Style { Background = 10 });
    Expect(pixels[3] == 0, "background");
}

using (var form = new Session(new Source(1, 1)))
{
    form.SetField(0, 1, "");
    Expect(form.Fields(0)[1] == "", "clear");
    form.SetField(0, 1, null);
    Expect(form.Fields(0).Count == 0, "restore");
}
Console.WriteLine("Kernel ABI, layers, forms, image and error paths passed");

using var sample = Input.Sample();
using var session = new Session([new Source(1, 4)]);
Sheet[] Snapshot() => session.Pages().Select((p, i) =>
{
    var layer = session.Layer(i);
    return new Sheet(sample, p, layer.Style, layer.Marks);
}).ToArray();
Expect(sample.Count == 4 && !sample.ReadOnly, "open sample");
Console.WriteLine($"Sample {sample.Sizes[0]} {sample.Info(0)}");
var original = PdfExport.Build(Snapshot());
using (var stream = typeof(Input).Assembly.GetManifestResourceStream("Field-Notes.pdf")!)
{
    var bytes = new byte[stream.Length];
    stream.ReadExactly(bytes);
    Expect(original.SequenceEqual(bytes), "unmodified document");
}
session.Apply(Edit.Right, 0);
session.Crop(0, new(.1, .1, .7, .75));
session.Splice(0, 0, 0, new Mark(Kind.Rectangle, new(.15,.2,.25,.3), 0xff0022, 6),
    new Mark(Kind.Text, new(.25,.5,.38,.15), 0x222244, Text: "湖岸 PreviewOn"),
    new Mark(Kind.Highlight, new(.2,.2,.3,.1), 0xffee00));
var rotated = Snapshot()[0];
var output = PdfExport.Build([rotated, Snapshot()[2], rotated]);
using var reloaded = Input.Pdf(output, "copy.pdf");
Expect(reloaded.Count == 3 && reloaded.Info(0).Annotations == sample.Info(0).Annotations + 3, "export annotations");
var copy = new Sheet(reloaded, new Page(1, 1, 0, 0, 0, 0, Box.Full), default, []);
var before = Raster.Display(rotated, 800);
var after = Raster.Display(copy, 800);
Expect(before.Width == after.Width && before.Height == after.Height, "dimensions");
var difference = before.Bytes.Zip(after.Bytes, (a, b) => Math.Abs(a-b)).Average();
Console.WriteLine($"PDF reloaded. Mean channel error {difference:F3}");
Expect(difference < 3, "render after PDF export");
var tmp = Path.Combine(Path.GetTempPath(), $"previewon-{Guid.NewGuid()}.png");
try
{
    File.WriteAllBytes(tmp, Raster.Encode(rotated, 600, false));
    using var image = await Input.Open(tmp);
    var photo = new Sheet(image, new Page(1, 1, 0, 1, 0, 0, Box.Full), new Style { Warmth = .4 }, []);
    var mixed = PdfExport.Build([photo, rotated]);
    using var loaded = Input.Pdf(mixed, "mixed");
    Expect(loaded.Count == 2 && loaded.Info(0).Intrinsic == 1, "image PDF");
    var photoBefore = Raster.Display(photo, 600);
    var photoAfter = Raster.Display(new Sheet(loaded, new Page(1, 1, 0, 0, 0, 0, Box.Full), default, []), 600);
    Expect(photoBefore.Bytes.Zip(photoAfter.Bytes, (a,b) => Math.Abs(a-b)).Average() < 3, "image pixels in PDF");
    Expect(Raster.Encode(photo, 400, true).Length > 0, "jpeg");
}
finally { File.Delete(tmp); }
Console.WriteLine("Mixed image and PDF readback passed");

using (var fixture = Raster.Render(rotated, 160))
{
    foreach (var format in new[] { System.Drawing.Imaging.ImageFormat.Png, System.Drawing.Imaging.ImageFormat.Jpeg,
        System.Drawing.Imaging.ImageFormat.Bmp, System.Drawing.Imaging.ImageFormat.Gif, System.Drawing.Imaging.ImageFormat.Tiff })
    {
        using var stream = new MemoryStream();
        fixture.Save(stream, format);
        using var decoded = await Input.ClipboardImage(stream.ToArray());
        Expect(decoded.Count == 1 && decoded.Sizes[0].Width == fixture.Width && decoded.Sizes[0].Height == fixture.Height,
            $"WIC decode {format}");
    }
}
Console.WriteLine("Windows PNG, JPEG, BMP, GIF and TIFF decoding passed");

try
{
    // Indexed fixtures exercise both editor limits without allocating a full RGBA image.
    foreach (var (width, height, expectedHeight) in new[] { (9000, 6000, 600), (36000, 600, 15) })
    {
        using (var large = new System.Drawing.Bitmap(width, height, System.Drawing.Imaging.PixelFormat.Format1bppIndexed))
            large.Save(tmp, System.Drawing.Imaging.ImageFormat.Png);
        var frame = await Input.PreviewImage(tmp, 900);
        Expect(frame is { Width: 900 } && frame.Value.Height == expectedHeight &&
            frame.Value.Bytes.Length == 900 * expectedHeight * 4, $"preview {width} x {height}");
        try { using var full = await Input.Open(tmp); throw new Exception("scaled editor input"); }
        catch (InvalidDataException e) when (e.Message.Contains("尺寸过大")) { }
    }
    using (var icon = new System.Drawing.Bitmap(3, 2))
    {
        icon.SetPixel(0, 0, System.Drawing.Color.FromArgb(128, 255, 0, 0));
        icon.Save(tmp, System.Drawing.Imaging.ImageFormat.Png);
    }
    var small = await Input.PreviewImage(tmp, 1024);
    Expect(small is { Width: 3, Height: 2 } && small.Value.Bytes is [0, 0, 128, 128, 0, 0, 0, 0, ..],
        "premultiplied BGRA without upscaling");
    using (var landscape = new System.Drawing.Bitmap(80, 40))
    using (var data = new MemoryStream())
    {
        using (var g = System.Drawing.Graphics.FromImage(landscape))
        {
            g.Clear(System.Drawing.Color.Blue);
            g.FillRectangle(System.Drawing.Brushes.Red, 0, 0, 40, 40);
        }
        landscape.Save(data, System.Drawing.Imaging.ImageFormat.Jpeg);
        // JPEG APP1 with a single EXIF orientation tag (6 = 90 degrees clockwise).
        var orientation = Convert.FromHexString("FFE100224578696600004D4D002A00000008000101120003000000010006000000000000");
        var jpeg = data.ToArray();
        File.WriteAllBytes(tmp, [.. jpeg.AsSpan(0, 2), .. orientation, .. jpeg.AsSpan(2)]);
        var portrait = await Input.PreviewImage(tmp, 40);
        Expect(portrait is { Width: 20, Height: 40 } && portrait.Value.Bytes[2] > 220 && portrait.Value.Bytes[^4] > 220,
            "EXIF rotation after scaling");
    }
    try { await Input.PreviewImage(tmp, 100, new CancellationToken(true)); throw new Exception("cancelled preview"); }
    catch (OperationCanceledException) { }
    File.WriteAllBytes(tmp, original);
    Expect(await Input.PreviewImage(tmp, 100) == null, "route PDF content to the paged viewer");
}
finally { File.Delete(tmp); }
Console.WriteLine("Large and panoramic image previews, alpha, cancellation and PDF routing passed");

var matches = Enumerable.Range(0, 4).Where(i => TextLayer.Read(new Sheet(sample,
    new Page(1, 1, (uint)i, 0, 0, 0, Box.Full), default, [])).Find("湖岸").Any()).ToArray();
Expect(matches.SequenceEqual([1,2,3]), "Chinese PDF search");
Console.WriteLine("Chinese text search passed");

using var book = new Book([Input.Sample(), Input.Sample(), Input.Empty()]);
Expect(book.Dirty && book.Sheets.Length == 9, "multifile insertion");
Expect(Book.Review(book.Sheets).Length == 4, "byte-identical source review");
book.Kernel.Batch(Edit.Move, [0, 4], 3);
book.Refresh();
Expect(book.Sheets[3].Page.Offset == 0 && book.Sheets[4].Page.Offset == 0, "multi-page reorder");
book.Kernel.Apply(Edit.Undo);
book.Refresh();
Expect(book.Sheets[0].Page.Id == 1, "multi-page undo");
var paper = book.Sheets[^1];
foreach (var turns in new uint[] { 0, 1, 2, 3 })
{
    var cropped = paper with { Page = paper.Page with { Crop = new(.1,.3,.5,.65), Turns = turns } };
    var point = new Dot(.41, .68);
    var mapped = cropped.ToView(cropped.ToSource(point));
    Expect(Math.Abs(mapped.X - point.X) < 1e-7 && Math.Abs(mapped.Y - point.Y) < 1e-7, "crop/turn inverse");
    var region = cropped.Selection(new(.1,.15), new(.78,.85));
    var view = cropped.View(region);
    Expect(Math.Abs(view.X - .1) < 1e-7 && Math.Abs(view.Height - .7) < 1e-7, "mapped region");
}
var bounds = new Box(.18,.22,.54,.36);
var pen = new Dot[] { new(.2,.24), new(.31,.4), new(.57,.27) };
var decorations = Enum.GetValues<Kind>().Select(kind => new Mark(kind, bounds, 0xD0223F, 3, 24,
    kind is Kind.Text or Kind.Note ? "湖岸 123" : "",
    kind switch
    {
        Kind.Line or Kind.Arrow => pen[..2],
        Kind.Ink or Kind.Polygon or Kind.Signature => pen,
        _ => null
    })).ToArray();
var examples = decorations.Select(m => paper with { Marks = [m] }).ToArray();
using (var annotations = Input.Pdf(PdfExport.Build(examples), "annotations.pdf"))
{
    for (int i = 0; i < examples.Length; ++i)
    {
        var exported = new Sheet(annotations, new(1, 1, (uint)i, 0, 0, 0, Box.Full), default, []);
        var pixels = Raster.Display(exported, 500);
        var screen = Raster.Display(examples[i], 500);
        Expect(pixels.Bytes.Count(b => b < 245) > 30, $"empty annotation {decorations[i].Kind}");
        double annotationDelta = pixels.Bytes.Zip(screen.Bytes, (a, b) => Math.Abs(a-b)).Average();
        Expect(annotationDelta < 2, $"{decorations[i].Kind} appearance mismatch {annotationDelta}");
    }
}
var sign = decorations.Single(m => m.Kind == Kind.Signature);
var signed = paper with { Marks = [sign, sign with { Traits = Mark.Continuation, Points = [new(.55,.5), new(.7,.4)] }] };
using (var ink = Input.Pdf(PdfExport.Build([signed]), "ink.pdf"))
    Expect(ink.Info(0).Annotations == 1, "grouped signature");
Console.WriteLine("All 13 mark appearances, grouped signature, blank page and transforms passed");

var folder = Directory.CreateTempSubdirectory("PreviewOn-");
var path = Path.Combine(folder.FullName, "带 空格.pdf");
var dest = Path.Combine(folder.FullName, "另存副本.pdf");
var alias = Path.Combine(folder.FullName, "同一文件.pdf");
try
{
    File.WriteAllBytes(path, original);
    if (TestFiles.CreateHardLinkW(alias, path, 0) != 0)
    {
        try { CopyWriter.Save(alias, output, [path]); throw new Exception("hard link accepted"); }
        catch (IOException) { }
    }
    try { CopyWriter.Save(path, output, [path]); throw new Exception("overwrote source"); }
    catch (IOException) { }
    CopyWriter.Save(dest, output, [path]);
    CopyWriter.Save(dest, original, [path]);
    Expect(File.ReadAllBytes(dest).SequenceEqual(original) && File.ReadAllBytes(path).SequenceEqual(original), "atomic file replacement");
    using var reopened = await Input.Open(dest);
    Expect(reopened.Count == 4, "re-opened file");
    try { using var invalid = Input.Pdf("not a pdf"u8.ToArray(), "invalid"); throw new Exception("invalid file"); }
    catch (InvalidDataException) { }
}
finally
{
    File.Delete(dest);
    File.Delete(alias);
    File.Delete(path);
    folder.Delete();
}
Console.WriteLine("File protection, replacement and invalid input passed");

if (args.Contains("--ocr"))
{
    var ocr = await TextLayer.Recognize(Snapshot()[1]);
    Expect(ocr.Text.Length > 0, "Windows OCR result");
    Console.WriteLine($"Local Windows OCR returned {ocr.Text.Length} characters");
}

using (var linked = new PdfSharp.Pdf.PdfDocument())
{
    var from = linked.AddPage();
    var to = linked.AddPage();
    linked.Outlines.Add("中文目录", to);
    from.AddDocumentLink(new PdfSharp.Pdf.PdfRectangle(new PdfSharp.Drawing.XRect(10, 10, 90, 90)), 2);
    using var temp = new MemoryStream();
    linked.Save(temp, false);
    using var source = Input.Pdf(temp.ToArray(), "linked.pdf");
    var s0 = new Sheet(source, new(1, 1, 0, 0, 0, 0, Box.Full), default, []);
    var s1 = new Sheet(source, new(2, 1, 1, 0, 0, 0, Box.Full), new Style { Bookmarked = 1 }, []);
    var hit = new Dot(50d / source.Sizes[0].Width, 50d / source.Sizes[0].Height);
    Expect(source.LinkAt(0, hit) == 1, "original link");
    using var moved = Input.Pdf(PdfExport.Build([s1, s0]), "moved.pdf");
    Expect(moved.LinkAt(1, hit) == 0 && moved.Chapters.Count == 2 && moved.Chapters.All(c => c.Offset == 0), "rewritten links and outlines");
    using var subset = Input.Pdf(PdfExport.Build([s0]), "subset.pdf");
    Expect(subset.LinkAt(0, hit) < 0 && subset.Info(0).Annotations == 0, "removed destinations");
}
Console.WriteLine("Internal link, outline and bookmark writeback passed");

using (var secured = new PdfSharp.Pdf.PdfDocument())
{
    secured.AddPage();
    secured.SecuritySettings.OwnerPassword = "previewon-owner-fixture";
    secured.SecuritySettings.UserPassword = "previewon-reader-fixture";
    secured.SecuritySettings.PermitExtractContent = false;
    secured.SecuritySettings.PermitPrint = false;
    using var encrypted = new MemoryStream();
    secured.Save(encrypted, false);
    var bytes = encrypted.ToArray();
    try { using var locked = Input.Pdf(bytes, "locked.pdf"); throw new Exception("missing password"); }
    catch (PasswordRequired) { }
    using var unlocked = Input.Pdf(bytes, "locked.pdf", password: "previewon-reader-fixture");
    Expect(unlocked.ReadOnly && !unlocked.CanCopy && !unlocked.CanPrint, "document permissions");
    using var restricted = new Book([unlocked]);
    Error(-9, () => restricted.Kernel.Apply(Edit.Right));
}
Console.WriteLine("Password and document permission handling passed");

internal static partial class TestFiles
{
    [System.Runtime.InteropServices.LibraryImport("kernel32.dll",
        StringMarshalling = System.Runtime.InteropServices.StringMarshalling.Utf16)]
    internal static partial int CreateHardLinkW(string path, string original, nint attributes);
}
