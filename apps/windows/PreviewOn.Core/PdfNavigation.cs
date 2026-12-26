using PdfSharp.Pdf;
using PdfSharp.Pdf.IO;
using static PreviewOn.Core.PdfNative;

namespace PreviewOn.Core;

// Resolve destinations against original page identities. A copied destination
// resolves to its first surviving instance. Never follow a script or remote action.
internal sealed class PdfNavigation
{
    private readonly Dictionary<(Input, int), int> first = [];
    private readonly List<(int Page, string Title)> titles = [];
    private readonly List<(int Page, int Target, PdfRect Bounds)> links = [];

    public PdfNavigation(Sheet[] pages)
    {
        for (int i = 0; i < pages.Length; i++)
        {
            var s = pages[i];
            first.TryAdd((s.Source, (int)s.Page.Offset), i);
            if (s.Style.Bookmarked != 0) titles.Add((i, $"书签 · 第 {i + 1} 页"));
        }
        foreach (var input in pages.Select(p => p.Source).Distinct())
            foreach (var chapter in input.Chapters)
                if (first.TryGetValue((input, chapter.Offset), out int page))
                    titles.Add((page, chapter.Title));
        titles.Sort((a, b) => a.Page.CompareTo(b.Page));
    }

    public int RemapLinks(Sheet sheet, int index, nint imported)
    {
        int expected = sheet.Geometry.Annotations;
        if (expected == 0) return 0;
        return sheet.Source.WithPage((int)sheet.Page.Offset, source =>
        {
            for (int i = expected - 1; i >= 0; i--)
            {
                var annot = FPDFPage_GetAnnot(source, i);
                if (annot == 0) continue;
                try
                {
                    int offset = sheet.Source.LinkTarget(FPDFAnnot_GetLink(annot));
                    if (offset < 0 || FPDFAnnot_GetRect(annot, out var rect) == 0) continue;
                    Check(FPDFPage_RemoveAnnot(imported, i));
                    if (first.TryGetValue((sheet.Source, offset), out int dest)) links.Add((index, dest, rect));
                    else --expected;
                }
                finally { FPDFPage_CloseAnnot(annot); }
            }
            return expected;
        });
    }

    public byte[] Write(byte[] data)
    {
        if (titles.Count == 0 && links.Count == 0) return data;
        using var input = new MemoryStream(data, false);
        using var doc = PdfReader.Open(input, PdfDocumentOpenMode.Modify);
        foreach (var (page, title) in titles) doc.Outlines.Add(title, doc.Pages[page]);
        foreach (var (page, target, b) in links)
            doc.Pages[page].AddDocumentLink(new PdfRectangle(new PdfSharp.Drawing.XRect(
                b.Left, b.Bottom, b.Right - b.Left, b.Top - b.Bottom)), target + 1);
        using var output = new MemoryStream();
        doc.Save(output, false);
        return output.ToArray();
    }

    public void Verify(Input copy)
    {
        if (!titles.SequenceEqual(copy.Chapters.Select(c => (c.Offset, c.Title))))
            throw new InvalidDataException("书签或目录回读不一致。");
    }
}
