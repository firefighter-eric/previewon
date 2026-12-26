using System.Text;
using static PreviewOn.Kernel.Native;

namespace PreviewOn.Kernel;

/// <summary>One caller at a time. Returned snapshots own all their buffers.</summary>
public sealed unsafe class Session : IDisposable
{
    private readonly Owner handle;

    static Session()
    {
        if (po_abi_version() != 1 || sizeof(Source) != 16 || sizeof(Page) != 64 ||
            sizeof(State) != 16 || sizeof(Box) != 32 || sizeof(Style) != 56 ||
            sizeof(MarkView) != 88 || sizeof(FieldView) != 16 || sizeof(Dot) != 16 ||
            sizeof(PageRef) != 16 || sizeof(Reuse) != 8)
            throw new BadImageFormatException("PreviewOn 内核版本或平台架构不匹配。");
    }

    public static uint MaxPages => po_max_pages();
    private static int Check(int code) => code < 0 ? throw new KernelException(code) : code;
    public Session(Source[] sources, bool readOnly = false)
    {
        fixed (Source* p = sources)
        {
            Check(po_create(p, (uint)sources.Length, (byte)(readOnly ? 1 : 0), out var h));
            handle = new Owner(h);
        }
    }

    public Session(Source form)
    {
        Check(po_create_form(form, out var h));
        handle = new Owner(h);
    }

    public void Dispose() => handle.Dispose();

    public State State
    {
        get { Check(po_state(handle, out var state)); return state; }
    }

    public Page[] Pages()
    {
        var pages = new Page[State.Count];
        fixed (Page* p = pages) Check(po_copy_pages(handle, p, (uint)pages.Length));
        return pages;
    }

    public int Apply(Edit op, int index = 0, int destination = 0) =>
        Check(po_edit(handle, op, (uint)index, (uint)destination));

    public int Batch(Edit op, int[] indices, int destination = 0)
    {
        fixed (int* p = indices)
            return Check(po_edit_pages(handle, op, (uint*)p, (uint)indices.Length, (uint)destination));
    }

    public int Insert(int index, Source[] sources)
    {
        fixed (Source* p = sources)
            return Check(po_insert(handle, (uint)index, p, (uint)sources.Length));
    }

    public bool Retains(ulong id) => Check(po_retains_source(handle, id)) != 0;
    public void MarkSaved(ulong revision) => Check(po_mark_saved(handle, revision));
    public int Crop(int index, Box rect) => Check(po_crop(handle, (uint)index, rect));

    public static Box Map(Box bounds, Box selection, uint turns)
    {
        Check(po_map_selection(bounds, selection, turns, out var box));
        return box;
    }

    public int Highlight(int index, Box[] rects)
    {
        fixed (Box* p = rects)
            return Check(po_highlight(handle, (uint)index, p, (uint)rects.Length));
    }

    public Box[] Highlights(int index)
    {
        var boxes = new Box[Pages()[index].HighlightCount];
        fixed (Box* p = boxes) Check(po_copy_highlights(handle, (uint)index, p, (uint)boxes.Length));
        return boxes;
    }

    public (Style Style, Mark[] Marks) Layer(int index)
    {
        int count = Check(po_page_style(handle, (uint)index, out var style));
        var marks = new Mark[count];
        for (uint i = 0; i < count; i++)
        {
            Check(po_get_mark(handle, (uint)index, i, out var m));
            marks[i] = new(m.Kind, m.Bounds, m.Color, m.Weight, m.Size,
                Encoding.UTF8.GetString(m.Text, (int)m.TextCount),
                new ReadOnlySpan<Dot>(m.Points, (int)m.PointCount).ToArray(), m.Fill, m.Traits);
        }
        GC.KeepAlive(handle);
        return (style, marks);
    }

    public int Splice(int index, int first, int remove, params Mark[] insert)
    {
        // Pack inputs into two contiguous arenas. Rust copies both before returning.
        var text = new byte[insert.Sum(m => Encoding.UTF8.GetByteCount(m.Text))];
        var points = new Dot[insert.Sum(m => m.Points?.Length ?? 0)];
        var views = new MarkView[insert.Length];
        fixed (byte* t = text)
        fixed (Dot* p = points)
        fixed (MarkView* v = views)
        {
            int ti = 0, pi = 0;
            for (int i = 0; i < views.Length; ++i)
            {
                var m = insert[i];
                var n = Encoding.UTF8.GetBytes(m.Text, text.AsSpan(ti));
                m.Points?.CopyTo(points, pi);
                var length = m.Points?.Length ?? 0;
                views[i] = new MarkView
                {
                    Kind = m.Kind, Bounds = m.Bounds, Color = m.Color, Weight = m.Weight,
                    Size = m.Size, TextCount = (uint)n, Text = t + ti, PointCount = (uint)length,
                    Points = p + pi, Fill = m.Fill, Traits = m.Traits
                };
                ti += n;
                pi += length;
            }
            return Check(po_splice_marks(handle, (uint)index, (uint)first, (uint)remove, v, (uint)views.Length));
        }
    }

    public int SetStyle(int index, Style style) => Check(po_set_style(handle, (uint)index, style));

    public int SetField(int index, uint key, string? value)
    {
        if (value == null) return Check(po_set_field(handle, (uint)index, key, null, 0));
        var bytes = Encoding.UTF8.GetBytes(value + '\0'); // non-null even for a cleared field
        fixed (byte* p = bytes) return Check(po_set_field(handle, (uint)index, key, p, (uint)bytes.Length - 1));
    }

    public Dictionary<uint, string> Fields(int index)
    {
        var fields = new FieldView[Check(po_fields(handle, (uint)index, null, 0))];
        fixed (FieldView* p = fields) Check(po_fields(handle, (uint)index, p, (uint)fields.Length));
        var values = fields.ToDictionary(f => f.Key, f => Encoding.UTF8.GetString(f.Text, (int)f.Length));
        GC.KeepAlive(handle);
        return values;
    }

    public static int Adjust(Span<byte> rgba, int width, int height, Style style)
    {
        if (width <= 0 || height <= 0 || checked(width * height * 4) != rgba.Length)
            throw new ArgumentException("像素尺寸不匹配。");
        fixed (byte* p = rgba)
            return Check(po_adjust_rgba(p, (uint)rgba.Length, (uint)width, (uint)height, style));
    }

    public static Reuse[] Review(PageRef[] pages)
    {
        fixed (PageRef* p = pages)
        {
            var pairs = new Reuse[Check(po_review_pages(p, (uint)pages.Length, null, 0))];
            fixed (Reuse* r = pairs) Check(po_review_pages(p, (uint)pages.Length, r, (uint)pairs.Length));
            return pairs;
        }
    }
}
