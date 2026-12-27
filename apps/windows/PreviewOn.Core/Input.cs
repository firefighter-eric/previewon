using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
using PreviewOn.Kernel;
using static PreviewOn.Core.PdfNative;

namespace PreviewOn.Core;

public sealed class PasswordRequired(string name) : Exception($"“{name}”需要密码，或密码不正确。");
public sealed record Chapter(int Offset, string Title, int Depth);

/// <summary>One immutable input. The PDF buffer stays pinned until FPDF_CloseDocument.</summary>
public sealed class Input : IDisposable
{
    private GCHandle bytes;
    private nint document;
    private readonly Geometry?[] geometry;
    internal byte[] Data { get; }
    internal byte[]? Pixels { get; }
    internal nint Document => document != 0 ? document : throw new ObjectDisposedException(Name);
    public string? Path { get; }
    public string Name { get; }
    public bool IsPdf { get; }
    public bool Blank { get; }
    public bool CanCopy { get; } = true;
    public bool CanPrint { get; } = true;
    public string? Restriction { get; }
    public bool ReadOnly => Restriction != null;
    public int Count => Sizes.Length;
    public long Length => Data.LongLength;
    public SizeF[] Sizes { get; }
    public List<Chapter> Chapters { get; } = [];

    public static Input Sample()
    {
        using var stream = typeof(Input).Assembly.GetManifestResourceStream("Field-Notes.pdf")!;
        using var buffer = new MemoryStream();
        stream.CopyTo(buffer);
        return Pdf(buffer.ToArray(), "北境手记.pdf");
    }

    public static Input Empty() => new("空白页", null, [], null, 595, 842);
    public static async Task<Input> ClipboardImage(byte[] data)
    {
        var image = await Raster.Decode(data);
        return new Input("剪贴板图片", null, data, image.Bytes, image.Width, image.Height);
    }
    public static Input Pdf(byte[] data, string name, string? path = null, string? password = null) =>
        new(name, path, data, password);

    private const int HeaderSize = 1024;
    private static bool HasPdfHeader(ReadOnlySpan<byte> bytes) =>
        bytes[..Math.Min(HeaderSize, bytes.Length)].IndexOf("%PDF-"u8) >= 0;

    /// <summary>Read only the display pixels. A PDF needs the paged viewer and returns null.</summary>
    public static async Task<Pixels?> PreviewImage(string path, int longEdge, CancellationToken token = default)
    {
        using var file = File.OpenRead(path);
        var header = new byte[Math.Min(HeaderSize, file.Length)];
        await file.ReadExactlyAsync(header, token).ConfigureAwait(false);
        if (HasPdfHeader(header)) return null;
        file.Position = 0;
        return await Raster.DecodePreview(file, longEdge, token).ConfigureAwait(false);
    }

    public static async Task<Input> Open(string path, string? password = null)
    {
        var full = System.IO.Path.GetFullPath(path);
        var name = System.IO.Path.GetFileName(full);
        var data = await File.ReadAllBytesAsync(full).ConfigureAwait(false);
        if (HasPdfHeader(data))
            return Pdf(data, name, full, password);
        var image = await Raster.Decode(data).ConfigureAwait(false);
        return new Input(name, full, data, image.Bytes, image.Width, image.Height);
    }

    private Input(string name, string? path, byte[] data, byte[]? pixels, int width, int height)
    {
        (Name, Path, Data, Pixels) = (name, path, data, pixels);
        Blank = pixels == null;
        Sizes = [new SizeF(width, height)];
        geometry = [new Geometry(new Box(0, 0, width, height), 0, 0)];
    }

    private unsafe Input(string name, string? path, byte[] data, string? password)
    {
        (Name, Path, Data, IsPdf) = (name, path, data, true);
        lock (Gate)
        {
            try
            {
                bytes = GCHandle.Alloc(data, GCHandleType.Pinned);
                var pass = password == null ? null : Encoding.UTF8.GetBytes(password + '\0');
                fixed (byte* p = pass)
                    document = FPDF_LoadMemDocument64((void*)bytes.AddrOfPinnedObject(), (nuint)data.Length, p);
                if (document == 0)
                {
                    if (FPDF_GetLastError() == 4) throw new PasswordRequired(name);
                    throw new InvalidDataException($"无法读取 PDF「{name}」。请检查文件是否完整。");
                }
                int count = FPDF_GetPageCount(document);
                if (count <= 0 || count > Session.MaxPages) throw new InvalidDataException("PDF 页数无效或超出上限。");
                if (FPDF_GetSecurityHandlerRevision(document) >= 0)
                {
                    Restriction = "受保护的 PDF，仅供阅读";
                    uint permissions = FPDF_GetDocUserPermissions(document);
                    CanCopy = (permissions & 16) != 0;
                    CanPrint = (permissions & 4) != 0;
                }
                else if (FPDF_GetSignatureCount(document) > 0) Restriction = "含数字签名，仅供阅读";
                else if (FPDF_GetFormType(document) != 0) Restriction = "含交互表单，仅供阅读";
                Sizes = new SizeF[count];
                geometry = new Geometry?[count];
                for (int i = 0; i < count; ++i)
                {
                    Check(FPDF_GetPageSizeByIndexF(document, i, out var s));
                    if (!(s.Width is > 0 and < 1e6f && s.Height is > 0 and < 1e6f))
                        throw new InvalidDataException("PDF 页面尺寸异常。");
                    Sizes[i] = s;
                }
                ReadOutline(0, 0, []);
            }
            catch { Dispose(); throw; }
        }
    }

    private unsafe void ReadOutline(nint parent, int depth, HashSet<nint> seen)
    {
        if (depth >= 32) return;
        for (var item = FPDFBookmark_GetFirstChild(Document, parent); item != 0 && seen.Count < 10000 && seen.Add(item);
             item = FPDFBookmark_GetNextSibling(Document, item))
        {
            var dest = FPDFBookmark_GetDest(Document, item);
            if (dest == 0) dest = LocalDestination(FPDFBookmark_GetAction(item));
            var offset = dest == 0 ? -1 : FPDFDest_GetDestPageIndex(Document, dest);
            var length = FPDFBookmark_GetTitle(item, null, 0);
            if (offset >= 0 && offset < Count && length is > 2 and < 65536)
            {
                var buffer = new char[length / 2];
                fixed (char* p = buffer) FPDFBookmark_GetTitle(item, p, length);
                Chapters.Add(new(offset, new string(buffer).TrimEnd('\0'), depth));
            }
            ReadOutline(item, depth + 1, seen);
        }
    }

    internal T WithPage<T>(int index, Func<nint, T> read)
    {
        lock (Gate)
        {
            var page = Require(FPDF_LoadPage(Document, index));
            try { return read(page); }
            finally { FPDF_ClosePage(page); }
        }
    }

    public Geometry Info(int index)
    {
        if (!IsPdf) return geometry[index]!.Value;
        lock (Gate)
        {
            return geometry[index] ??= WithPage(index, page =>
            {
                Check(FPDF_GetPageBoundingBox(page, out var r));
                var box = new Box(r.Left, r.Bottom, r.Right - r.Left, r.Top - r.Bottom);
                if (!(box.Width > 0 && box.Height > 0)) throw new InvalidDataException("页面边界无效。");
                return new Geometry(box, (uint)FPDFPage_GetRotation(page), FPDFPage_GetAnnotCount(page));
            });
        }
    }

    public int LinkAt(int index, Dot source)
    {
        if (!IsPdf) return -1;
        var point = Info(index).Pdf(source);
        return WithPage(index, page =>
        {
            var link = FPDFLink_GetLinkAtPoint(page, point.X, point.Y);
            return LinkTarget(link);
        });
    }

    private nint LocalDestination(nint action) => action != 0 && FPDFAction_GetType(action) == 1
        ? FPDFAction_GetDest(Document, action) : 0;

    internal int LinkTarget(nint link)
    {
        if (link == 0) return -1;
        var dest = FPDFLink_GetDest(Document, link);
        if (dest == 0) dest = LocalDestination(FPDFLink_GetAction(link));
        return dest == 0 ? -1 : FPDFDest_GetDestPageIndex(Document, dest);
    }

    public void Dispose()
    {
        lock (Gate)
        {
            if (document != 0) FPDF_CloseDocument(document);
            document = 0;
            if (bytes.IsAllocated) bytes.Free();
        }
        GC.SuppressFinalize(this);
    }

    ~Input() => Dispose();
}
