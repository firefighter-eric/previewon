using System.Drawing;
using System.Runtime.InteropServices;

namespace PreviewOn.Core;

internal readonly record struct PdfRect(float Left, float Top, float Right, float Bottom);
internal readonly record struct Quad(PointF TopLeft, PointF TopRight, PointF BottomLeft, PointF BottomRight);

internal unsafe struct Writer
{
    public int Version;
    public delegate* unmanaged<Writer*, byte*, uint, int> Write;
    public nint Stream;
}

// The PDFium C API uses 32-bit unsigned long on both Windows targets.
// Serialize every PDFium call, including handle destruction, across all windows.
internal static unsafe partial class PdfNative
{
    const string Lib = "pdfium";
    internal static readonly object Gate = new();
    static PdfNative() => FPDF_InitLibrary();

    internal static nint Require(nint value) =>
        value != 0 ? value : throw new InvalidDataException("PDF 对象无法读取或创建。");
    internal static void Check(int success)
    {
        if (success == 0) throw new InvalidDataException("PDF 操作未成功，原件未更改。");
    }

    [LibraryImport(Lib)] internal static partial void FPDF_InitLibrary();
    [LibraryImport(Lib)] internal static partial nint FPDF_LoadMemDocument64(void* bytes, nuint length, byte* password);
    [LibraryImport(Lib)] internal static partial uint FPDF_GetLastError();
    [LibraryImport(Lib)] internal static partial void FPDF_CloseDocument(nint doc);
    [LibraryImport(Lib)] internal static partial int FPDF_GetPageCount(nint doc);
    [LibraryImport(Lib)] internal static partial int FPDF_GetPageSizeByIndexF(nint doc, int index, out SizeF size);
    [LibraryImport(Lib)] internal static partial int FPDF_GetSecurityHandlerRevision(nint doc);
    [LibraryImport(Lib)] internal static partial uint FPDF_GetDocUserPermissions(nint doc);
    [LibraryImport(Lib)] internal static partial int FPDF_GetSignatureCount(nint doc);
    [LibraryImport(Lib)] internal static partial int FPDF_GetFormType(nint doc);
    [LibraryImport(Lib)] internal static partial nint FPDF_LoadPage(nint doc, int index);
    [LibraryImport(Lib)] internal static partial void FPDF_ClosePage(nint page);
    [LibraryImport(Lib)] internal static partial int FPDFPage_GetRotation(nint page);
    [LibraryImport(Lib)] internal static partial int FPDF_GetPageBoundingBox(nint page, out PdfRect rect);
    [LibraryImport(Lib)] internal static partial nint FPDFBitmap_CreateEx(int width, int height, int format, nint buffer, int stride);
    [LibraryImport(Lib)] internal static partial void FPDFBitmap_Destroy(nint bitmap);
    [LibraryImport(Lib)] internal static partial void FPDF_RenderPageBitmap(nint bitmap, nint page, int x, int y, int width, int height, int rotate, int flags);
    [LibraryImport(Lib)] internal static partial nint FPDFText_LoadPage(nint page);
    [LibraryImport(Lib)] internal static partial void FPDFText_ClosePage(nint text);
    [LibraryImport(Lib)] internal static partial int FPDFText_CountChars(nint text);
    [LibraryImport(Lib)] internal static partial uint FPDFText_GetUnicode(nint text, int index);
    [LibraryImport(Lib)] internal static partial int FPDFText_GetCharBox(nint text, int index, out double left, out double right, out double bottom, out double top);
    [LibraryImport(Lib)] internal static partial nint FPDFBookmark_GetFirstChild(nint doc, nint parent);
    [LibraryImport(Lib)] internal static partial nint FPDFBookmark_GetNextSibling(nint doc, nint bookmark);
    [LibraryImport(Lib)] internal static partial uint FPDFBookmark_GetTitle(nint bookmark, char* buffer, uint length);
    [LibraryImport(Lib)] internal static partial nint FPDFBookmark_GetDest(nint doc, nint bookmark);
    [LibraryImport(Lib)] internal static partial nint FPDFBookmark_GetAction(nint bookmark);
    [LibraryImport(Lib)] internal static partial nint FPDFAction_GetDest(nint doc, nint action);
    [LibraryImport(Lib)] internal static partial uint FPDFAction_GetType(nint action);
    [LibraryImport(Lib)] internal static partial nint FPDFLink_GetAction(nint link);
    [LibraryImport(Lib)] internal static partial nint FPDFPage_GetAnnot(nint page, int index);
    [LibraryImport(Lib)] internal static partial nint FPDFAnnot_GetLink(nint annot);
    [LibraryImport(Lib)] internal static partial int FPDFAnnot_GetRect(nint annot, out PdfRect rect);
    [LibraryImport(Lib)] internal static partial int FPDFPage_RemoveAnnot(nint page, int index);
    [LibraryImport(Lib)] internal static partial int FPDFDest_GetDestPageIndex(nint doc, nint dest);
    [LibraryImport(Lib)] internal static partial nint FPDFLink_GetLinkAtPoint(nint page, double x, double y);
    [LibraryImport(Lib)] internal static partial nint FPDFLink_GetDest(nint doc, nint link);
    [LibraryImport(Lib)] internal static partial nint FPDF_CreateNewDocument();
    [LibraryImport(Lib)] internal static partial int FPDF_ImportPagesByIndex(nint doc, nint source, int* indices, uint count, int index);
    [LibraryImport(Lib)] internal static partial nint FPDFPage_New(nint doc, int index, double width, double height);
    [LibraryImport(Lib)] internal static partial void FPDFPage_SetRotation(nint page, int rotation);
    [LibraryImport(Lib)] internal static partial void FPDFPage_SetCropBox(nint page, float left, float bottom, float right, float top);
    [LibraryImport(Lib)] internal static partial int FPDFPage_GenerateContent(nint page);
    [LibraryImport(Lib)] internal static partial nint FPDFPageObj_NewImageObj(nint doc);
    [LibraryImport(Lib)] internal static partial void FPDFPageObj_Destroy(nint obj);
    [LibraryImport(Lib)] internal static partial int FPDFImageObj_SetBitmap(nint pages, int count, nint obj, nint bitmap);
    [LibraryImport(Lib)] internal static partial int FPDFImageObj_SetMatrix(nint obj, double a, double b, double c, double d, double e, double f);
    [LibraryImport(Lib)] internal static partial int FPDFPage_InsertObject(nint page, nint obj);
    [LibraryImport(Lib)] internal static partial int FPDFPage_GetAnnotCount(nint page);
    [LibraryImport(Lib)] internal static partial nint FPDFPage_CreateAnnot(nint page, int subtype);
    [LibraryImport(Lib)] internal static partial void FPDFPage_CloseAnnot(nint annot);
    [LibraryImport(Lib)] internal static partial int FPDFAnnot_SetRect(nint annot, in PdfRect rect);
    [LibraryImport(Lib)] internal static partial int FPDFAnnot_SetColor(nint annot, int type, uint r, uint g, uint b, uint a);
    [LibraryImport(Lib)] internal static partial int FPDFAnnot_SetFlags(nint annot, int flags);
    [LibraryImport(Lib)] internal static partial int FPDFAnnot_SetBorder(nint annot, float h, float v, float width);
    [LibraryImport(Lib)] internal static partial int FPDFAnnot_SetStringValue(nint annot, byte* key, char* value);
    [LibraryImport(Lib)] internal static partial int FPDFAnnot_AddInkStroke(nint annot, PointF* points, nuint count);
    [LibraryImport(Lib)] internal static partial int FPDFAnnot_AppendAttachmentPoints(nint annot, in Quad quad);
    [LibraryImport(Lib)] internal static partial int FPDFAnnot_SetAP(nint annot, int mode, char* value);
    [LibraryImport(Lib)] internal static partial int FPDF_SaveAsCopy(nint doc, Writer* writer, uint flags);
}
