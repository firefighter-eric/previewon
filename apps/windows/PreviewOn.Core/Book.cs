using PreviewOn.Kernel;

namespace PreviewOn.Core;

/// <summary>UI-thread ownership. Workers receive frozen sheets, never the Rust handle.</summary>
public sealed class Book : IDisposable
{
    private readonly Dictionary<ulong, Input> sources = [];
    private ulong nextId = 1;
    public Session Kernel { get; }
    public Sheet[] Sheets { get; private set; } = [];
    public State State { get; private set; }
    public string Name { get; }
    public string? Restriction { get; }
    public HashSet<string> Paths { get; } = new(StringComparer.OrdinalIgnoreCase);
    public bool Dirty => State.Dirty != 0;

    public Book(Input[] inputs)
    {
        if (inputs.Length == 0) throw new InvalidOperationException("请选择文档。");
        Restriction = inputs.FirstOrDefault(i => i.ReadOnly)?.Restriction;
        if (Restriction != null && inputs.Length > 1) throw new InvalidOperationException("请单独打开受限文件。");
        Name = inputs.Length == 1 ? inputs[0].Name : "合并文档.pdf";
        Kernel = new Session([new Source(nextId, (uint)inputs[0].Count)], Restriction != null);
        Track(inputs[0]);
        if (inputs.Length > 1) Insert(inputs[0].Count, inputs[1..]);
        else Refresh();
    }

    private void Track(Input input)
    {
        if (input.Path != null) Paths.Add(input.Path);
        sources[nextId++] = input;
    }

    public int Insert(int at, Input[] inputs)
    {
        if (inputs.Any(i => i.ReadOnly)) throw new InvalidOperationException("受限文件无法插入，请单独打开。");
        var added = inputs.Select((input, i) => new Source(nextId + (ulong)i, (uint)input.Count)).ToArray();
        int focus = Kernel.Insert(at, added);
        foreach (var input in inputs) Track(input);
        Refresh();
        return focus;
    }

    public void Refresh()
    {
        State = Kernel.State;
        var existing = Sheets.ToDictionary(p => p.Page.Id);
        Sheets = Kernel.Pages().Select((p, i) =>
        {
            if (existing.TryGetValue(p.Id, out var old) && old.Page == p) return old;
            if (p.LayerVersion == 0) return new Sheet(sources[p.Source], p, default, []);
            var layer = Kernel.Layer(i);
            return new Sheet(sources[p.Source], p, layer.Style, layer.Marks);
        }).ToArray();
        foreach (var id in sources.Keys.ToArray())
            if (!Kernel.Retains(id)) { sources[id].Dispose(); sources.Remove(id); }
    }

    public static Reuse[] Review(Sheet[] sheets)
    {
        var canonical = new Dictionary<Input, ulong>();
        foreach (var sheet in sheets)
        {
            if (canonical.ContainsKey(sheet.Source)) continue;
            var duplicate = canonical.FirstOrDefault(pair => pair.Key.Data.AsSpan().SequenceEqual(sheet.Source.Data));
            canonical[sheet.Source] = duplicate.Value == 0 ? sheet.Page.Source : duplicate.Value;
        }
        return Session.Review(sheets.Select(p => new PageRef(canonical[p.Source], p.Page.Offset)).ToArray());
    }

    public void Dispose()
    {
        Kernel.Dispose();
        foreach (var input in sources.Values) input.Dispose();
        sources.Clear();
    }
}
