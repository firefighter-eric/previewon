using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using PreviewOn.Kernel;
using static PreviewOn.Core.PdfNative;

namespace PreviewOn.Core;

public static unsafe class PdfExport
{
    public static byte[] Build(Sheet[] pages, CancellationToken cancel = default)
    {
        if (pages.Length == 0) throw new InvalidOperationException("没有可导出的页面。");
        var source = pages[0].Source;
        if (source.IsPdf && pages.Length == source.Count && pages.Select((p, i) =>
            p.Source == source && p.Page.Offset == i && p.Page.Crop == Box.Full && p.Page.Turns == 0 &&
            p.Marks.Length == 0 && p.Style == default).All(v => v))
            return source.Data.ToArray();
        if (pages.Any(p => p.Source.ReadOnly)) throw new InvalidOperationException("受限文档不能重新组页。");

        nint doc;
        lock (Gate) doc = Require(FPDF_CreateNewDocument());
        try
        {
            var annotations = new int[pages.Length];
            var navigation = new PdfNavigation(pages);
            for (int i = 0; i < pages.Length;)
            {
                cancel.ThrowIfCancellationRequested();
                int end = i + 1;
                var input = pages[i].Source;
                if (input.IsPdf)
                {
                    // Import a run together to share fonts and images across source pages.
                    // Split repeated page instances to keep their annotation lists independent.
                    HashSet<uint> seen = [pages[i].Page.Offset];
                    while (end < pages.Length && pages[end].Source == input && seen.Add(pages[end].Page.Offset)) end++;
                    var offsets = pages[i..end].Select(p => (int)p.Page.Offset).ToArray();
                    lock (Gate)
                    fixed (int* p = offsets)
                        Check(FPDF_ImportPagesByIndex(doc, input.Document, p, (uint)offsets.Length, i));
                }
                for (; i < end; i++)
                {
                    cancel.ThrowIfCancellationRequested();
                    lock (Gate) annotations[i] = Append(doc, i, pages[i], navigation);
                }
            }
            byte[] data;
            lock (Gate) data = Save(doc);
            data = navigation.Write(data);
            using var verified = Input.Pdf(data, "导出检查");
            if (verified.Count != pages.Length) throw new InvalidDataException("回读页数不符。");
            navigation.Verify(verified);
            for (int i = 0; i < pages.Length; i++)
            {
                cancel.ThrowIfCancellationRequested();
                var page = pages[i];
                var info = verified.Info(i);
                var size = verified.Sizes[i];
                if (info.Intrinsic != page.Rotation || info.Annotations != annotations[i] ||
                    Math.Abs(page.Size.Width - size.Width) > .05 || Math.Abs(page.Size.Height - size.Height) > .05)
                    throw new InvalidDataException($"第 {i + 1} 页的方向、尺寸或注解回读不一致，未写入文件。");
            }
            return data;
        }
        finally { lock (Gate) FPDF_CloseDocument(doc); }
    }

    private static int Append(nint doc, int index, Sheet sheet, PdfNavigation navigation)
    {
        var g = sheet.Geometry;
        var page = sheet.Source.IsPdf ? Require(FPDF_LoadPage(doc, index)) :
            Require(FPDFPage_New(doc, index, g.Width, g.Height));
        try
        {
            if (sheet.Source.Pixels != null)
            {
                using var image = Raster.ImageSource(sheet);
                var obj = Require(FPDFPageObj_NewImageObj(doc));
                try
                {
                    Raster.WithBitmap(image, ImageLockMode.ReadOnly, bitmap => Check(FPDFImageObj_SetBitmap(0, 0, obj, bitmap)));
                    Check(FPDFImageObj_SetMatrix(obj, g.Width, 0, 0, g.Height, 0, 0));
                }
                catch { FPDFPageObj_Destroy(obj); throw; }
                Check(FPDFPage_InsertObject(page, obj));
                Check(FPDFPage_GenerateContent(page));
            }
            var crop = sheet.Page.Crop;
            if (crop != Box.Full)
            {
                var l = g.Pdf(new(crop.X, crop.Y));
                var r = g.Pdf(new(crop.Right, crop.Top));
                FPDFPage_SetCropBox(page, l.X, l.Y, r.X, r.Y);
            }
            FPDFPage_SetRotation(page, (int)sheet.Rotation);
            int count = navigation.RemapLinks(sheet, index, page);
            for (int i = 0; i < sheet.Marks.Length;)
            {
                int end = i + 1;
                while (end < sheet.Marks.Length && (sheet.Marks[end].Traits & Mark.Continuation) != 0) ++end;
                Annotate(page, g, sheet.Marks[i..end]);
                i = end;
                ++count;
            }
            return count;
        }
        finally { FPDF_ClosePage(page); }
    }

    private static void Annotate(nint page, Geometry g, Mark[] group)
    {
        var m = group[0];
        var type = m.Kind switch
        {
            Kind.Highlight => 9, Kind.Underline => 10, Kind.StrikeOut => 12, Kind.Rectangle => 5, Kind.Ellipse => 6,
            Kind.Text or Kind.Note => 3, Kind.Ink or Kind.Signature => 15, _ => 13
        };
        var annot = Require(FPDFPage_CreateAnnot(page, type));
        try
        {
            var commands = Artwork.Appearance(group, g, out var box);
            var rect = new PdfRect(box.Left, box.Bottom, box.Right, box.Top);
            Check(FPDFAnnot_SetRect(annot, rect));
            Check(FPDFAnnot_SetFlags(annot, 4));
            Check(FPDFAnnot_SetColor(annot, 0, m.Color >> 16, (m.Color >> 8) & 255, m.Color & 255,
                m.Kind == Kind.Highlight ? 92u : 255u));
            if (type is 9 or 10 or 12)
            {
                var b = m.Bounds;
                Check(FPDFAnnot_AppendAttachmentPoints(annot, new Quad(g.Pdf(new(b.X, b.Top)), g.Pdf(new(b.Right, b.Top)),
                    g.Pdf(new(b.X, b.Y)), g.Pdf(new(b.Right, b.Y)))));
                if (m.Kind == Kind.Highlight) commands = "/GS gs\n" + commands;
            }
            if (type == 15)
            {
                foreach (var stroke in group)
                {
                    var points = stroke.Points!.Select(g.Pdf).ToArray();
                    fixed (PointF* p = points)
                        if (FPDFAnnot_AddInkStroke(annot, p, (nuint)points.Length) < 0) throw new InvalidDataException("笔迹写入失败。");
                }
            }
            if (m.Text.Length > 0)
            {
                fixed (byte* key = "Contents\0"u8)
                fixed (char* value = m.Text) Check(FPDFAnnot_SetStringValue(annot, key, value));
            }
            fixed (char* value = commands) Check(FPDFAnnot_SetAP(annot, 0, value));
        }
        finally { FPDFPage_CloseAnnot(annot); }
    }

    [UnmanagedCallersOnly]
    private static int WriteBlock(Writer* writer, byte* data, uint size)
    {
        try
        {
            var stream = (MemoryStream)GCHandle.FromIntPtr(writer->Stream).Target!;
            stream.Write(new ReadOnlySpan<byte>(data, checked((int)size)));
            return 1;
        }
        catch { return 0; } // Never unwind through the native callback.
    }

    private static byte[] Save(nint doc)
    {
        using var stream = new MemoryStream();
        var handle = GCHandle.Alloc(stream);
        try
        {
            var writer = new Writer { Version = 1, Write = &WriteBlock, Stream = GCHandle.ToIntPtr(handle) };
            Check(FPDF_SaveAsCopy(doc, &writer, 2));
            return stream.ToArray();
        }
        finally { handle.Free(); }
    }
}
