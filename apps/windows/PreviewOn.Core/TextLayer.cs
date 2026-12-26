using System.Text;
using System.Runtime.InteropServices.WindowsRuntime;
using PreviewOn.Kernel;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using static PreviewOn.Core.PdfNative;

namespace PreviewOn.Core;

public sealed record TextHit(string Text, Box[] Boxes);

public sealed class TextLayer
{
    private readonly StringBuilder content = new();
    private readonly List<Box> boxes = [];
    public string Text => content.ToString().Trim();
    public bool Recognized { get; private set; }

    private void Append(string text, Box box)
    {
        content.Append(text);
        foreach (var _ in text) boxes.Add(box);
    }

    public static TextLayer Read(Sheet sheet)
    {
        var layer = new TextLayer();
        if (!sheet.Source.IsPdf) return layer;
        var g = sheet.Geometry;
        var crop = sheet.Page.Crop;
        return sheet.Source.WithPage((int)sheet.Page.Offset, page =>
        {
            var text = Require(FPDFText_LoadPage(page));
            try
            {
                int count = FPDFText_CountChars(text);
                if (count > 2_000_000) throw new InvalidDataException("页面文字过多。");
                for (int i = 0; i < count; ++i)
                {
                    var u = FPDFText_GetUnicode(text, i);
                    if (u == 0 || !Rune.IsValid(u) || u == '\r') continue;
                    if (u == '\n') { layer.Append("\n", default); continue; }
                    if (FPDFText_GetCharBox(text, i, out var l, out var r, out var b, out var t) == 0) continue;
                    var box = g.Normalize(l, b, r, t);
                    if (!crop.Contains(new(box.X + box.Width / 2, box.Y + box.Height / 2))) continue;
                    var x = Math.Max(box.X, crop.X);
                    var y = Math.Max(box.Y, crop.Y);
                    layer.Append(char.ConvertFromUtf32((int)u),
                        new(x, y, Math.Min(crop.Right, box.Right) - x, Math.Min(crop.Top, box.Top) - y));
                }
                return layer;
            }
            finally { FPDFText_ClosePage(text); }
        });
    }

    public static async Task<TextLayer> Recognize(Sheet sheet)
    {
        if (!sheet.Source.CanCopy) throw new InvalidOperationException("此文档不允许提取文字。");
        var engine = OcrEngine.TryCreateFromUserProfileLanguages()
            ?? throw new InvalidOperationException("Windows 没有可用的 OCR 语言包，请在系统语言设置中添加文字识别。");
        var pixels = Raster.Display(sheet with { Marks = [] }, Math.Min(2600, (int)OcrEngine.MaxImageDimension));
        using var bitmap = SoftwareBitmap.CreateCopyFromBuffer(pixels.Bytes.AsBuffer(), BitmapPixelFormat.Bgra8,
            pixels.Width, pixels.Height, BitmapAlphaMode.Premultiplied);
        var result = await engine.RecognizeAsync(bitmap);
        var layer = new TextLayer { Recognized = true };
        foreach (var line in result.Lines)
        {
            foreach (var word in line.Words)
            {
                var b = word.BoundingRect;
                var rect = sheet.Selection(new(Math.Clamp(b.X / pixels.Width, 0, 1), Math.Clamp(b.Y / pixels.Height, 0, 1)),
                    new(Math.Clamp(b.Right / pixels.Width, 0, 1), Math.Clamp(b.Bottom / pixels.Height, 0, 1)));
                layer.Append(word.Text, rect);
                if (word.Text.Length > 0 && char.IsAsciiLetterOrDigit(word.Text[^1])) layer.Append(" ", default);
            }
            layer.Append("\n", default);
        }
        return layer;
    }

    public IEnumerable<TextHit> Find(string query, bool matchCase = false, bool wholeWord = false)
    {
        if (query.Length == 0) yield break;
        var text = content.ToString();
        var comparison = matchCase ? StringComparison.Ordinal : StringComparison.OrdinalIgnoreCase;
        int at = 0;
        while ((at = text.IndexOf(query, at, comparison)) >= 0)
        {
            var end = at + query.Length;
            if (!wholeWord || ((at == 0 || !char.IsLetterOrDigit(text[at - 1])) &&
                                (end == text.Length || !char.IsLetterOrDigit(text[end]))))
            {
                var start = Math.Max(0, at - 14);
                var snippet = text[start..Math.Min(end + 28, text.Length)].Replace('\n', ' ').Trim();
                yield return new(snippet, Lines(boxes.GetRange(at, query.Length)));
            }
            at = end;
        }
    }

    public TextHit Select(Box rect)
    {
        var indices = Enumerable.Range(0, boxes.Count).Where(i =>
        {
            var b = boxes[i];
            return b.Width > 0 && b.Height > 0 && rect.Contains(new(b.X + b.Width / 2, b.Y + b.Height / 2));
        }).ToArray();
        var text = new StringBuilder();
        int previous = -1;
        foreach (int i in indices)
        {
            if (previous >= 0 && i > previous + 1)
            {
                var gap = content.ToString(previous + 1, i - previous - 1);
                text.Append(string.IsNullOrWhiteSpace(gap) ? gap : "\n");
            }
            text.Append(content[i]);
            previous = i;
        }
        return new(text.ToString().Trim(), Lines(indices.Select(i => boxes[i])));
    }

    private static Box[] Lines(IEnumerable<Box> glyphs)
    {
        var result = new List<Box>();
        foreach (var b in glyphs)
        {
            if (b.Width <= 0 || b.Height <= 0) continue;
            if (result.Count > 0)
            {
                var a = result[^1];
                if (Math.Min(a.Top, b.Top) - Math.Max(a.Y, b.Y) > Math.Min(a.Height, b.Height) * .3 &&
                    b.X - a.Right < .025 && a.X - b.Right < .025)
                {
                    double x = Math.Min(a.X, b.X), y = Math.Min(a.Y, b.Y);
                    result[^1] = new(x, y, Math.Max(a.Right, b.Right) - x, Math.Max(a.Top, b.Top) - y);
                    continue;
                }
            }
            result.Add(b);
        }
        return result.ToArray();
    }
}
