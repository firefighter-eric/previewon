using System.Runtime.InteropServices;

namespace PreviewOn.Kernel;

internal sealed class Owner : SafeHandle
{
    internal Owner(nint value) : base(0, true) => SetHandle(value);
    public override bool IsInvalid => handle == 0;
    protected override bool ReleaseHandle()
    {
        Native.po_destroy(handle);
        return true;
    }
}

[StructLayout(LayoutKind.Sequential)]
internal unsafe struct MarkView
{
    internal Box Bounds;
    internal double Weight, Size;
    internal Kind Kind;
    internal uint Color, TextCount, PointCount;
    internal byte* Text;
    internal Dot* Points;
    internal uint Fill, Traits;
}

[StructLayout(LayoutKind.Sequential)]
internal unsafe struct FieldView
{
    internal uint Key, Length;
    internal byte* Text;
}

internal static unsafe partial class Native
{
    const string Library = "previewon_ffi";
    [LibraryImport(Library)] internal static partial uint po_abi_version();
    [LibraryImport(Library)] internal static partial uint po_max_pages();
    [LibraryImport(Library)] internal static partial int po_create(Source* sources, uint count, byte readOnly, out nint handle);
    [LibraryImport(Library)] internal static partial int po_create_form(in Source source, out nint handle);
    [LibraryImport(Library)] internal static partial void po_destroy(nint handle);
    [LibraryImport(Library)] internal static partial int po_state(Owner handle, out State state);
    [LibraryImport(Library)] internal static partial int po_copy_pages(Owner handle, Page* pages, uint count);
    [LibraryImport(Library)] internal static partial int po_copy_highlights(Owner handle, uint index, Box* rects, uint count);
    [LibraryImport(Library)] internal static partial int po_edit(Owner handle, Edit op, uint index, uint destination);
    [LibraryImport(Library)] internal static partial int po_edit_pages(Owner handle, Edit op, uint* indices, uint count, uint destination);
    [LibraryImport(Library)] internal static partial int po_insert(Owner handle, uint index, Source* sources, uint count);
    [LibraryImport(Library)] internal static partial int po_crop(Owner handle, uint index, Box rect);
    [LibraryImport(Library)] internal static partial int po_highlight(Owner handle, uint index, Box* rects, uint count);
    [LibraryImport(Library)] internal static partial int po_map_selection(Box crop, Box selection, uint turns, out Box mapped);
    [LibraryImport(Library)] internal static partial int po_page_style(Owner handle, uint index, out Style style);
    [LibraryImport(Library)] internal static partial int po_set_style(Owner handle, uint index, in Style style);
    [LibraryImport(Library)] internal static partial int po_adjust_rgba(byte* pixels, uint length, uint width, uint height, in Style style);
    [LibraryImport(Library)] internal static partial int po_get_mark(Owner handle, uint index, uint at, out MarkView mark);
    [LibraryImport(Library)] internal static partial int po_splice_marks(Owner handle, uint index, uint at, uint remove, MarkView* marks, uint count);
    [LibraryImport(Library)] internal static partial int po_set_field(Owner handle, uint index, uint key, byte* text, uint length);
    [LibraryImport(Library)] internal static partial int po_fields(Owner handle, uint index, FieldView* fields, uint count);
    [LibraryImport(Library)] internal static partial int po_retains_source(Owner handle, ulong id);
    [LibraryImport(Library)] internal static partial int po_review_pages(PageRef* pages, uint count, Reuse* pairs, uint capacity);
    [LibraryImport(Library)] internal static partial int po_mark_saved(Owner handle, ulong revision);
}
