using System.Runtime.InteropServices;

namespace PreviewOn.Kernel;

public enum Edit : uint { Move = 1, Remove, Duplicate, Left, Right, ClearHighlights, Undo, Redo }
public enum Kind : uint
{
    Highlight = 1, Underline, StrikeOut, Rectangle, Ellipse, Line, Arrow,
    Ink, Text, Note, Signature, Star, Polygon
}

[StructLayout(LayoutKind.Sequential)]
public readonly record struct Source(ulong Id, uint Count);
[StructLayout(LayoutKind.Sequential)]
public readonly record struct PageRef(ulong Source, uint Offset);
[StructLayout(LayoutKind.Sequential)]
public readonly record struct Reuse(uint First, uint Again);
[StructLayout(LayoutKind.Sequential)]
public readonly record struct State(ulong Revision, uint Count, byte Dirty, byte ReadOnly, byte CanUndo, byte CanRedo);
[StructLayout(LayoutKind.Sequential)]
public readonly record struct Page(ulong Id, ulong Source, uint Offset, uint Turns, uint HighlightCount, uint LayerVersion, Box Crop);
[StructLayout(LayoutKind.Sequential)]
public readonly record struct Dot(double X, double Y);
[StructLayout(LayoutKind.Sequential)]
public readonly record struct Box(double X, double Y, double Width, double Height)
{
    public static readonly Box Full = new(0, 0, 1, 1);
    public double Right => X + Width;
    public double Top => Y + Height;
    public bool Contains(Dot p) => p.X >= X && p.X <= Right && p.Y >= Y && p.Y <= Top;
}

[StructLayout(LayoutKind.Sequential)]
public record struct Style(double Exposure, double Brightness, double Contrast, double Saturation,
    double Warmth, double Sharpness, byte FlipX, byte FlipY, byte Bookmarked, byte Background);

public sealed record Mark(Kind Kind, Box Bounds, uint Color, double Weight = 2, double Size = 18,
    string Text = "", Dot[]? Points = null, uint Fill = 0, uint Traits = 0)
{
    public const uint Continuation = 16;
}

public sealed class KernelException(int code) : Exception(code switch
{
    -2 => "请选择至少一页。", -3 => "文档来源无效。", -4 => "页数、图像或标记超出处理上限。",
    -5 => "页码或标记位置无效。", -6 => "文档至少需要保留一页。", -7 => "没有可恢复的操作。",
    -8 => "请在页面内选择有效区域。", -9 => "此文档只允许阅读。", -10 => "标记内容或操作参数无效。",
    -11 => "当前内容已变化，请重新导出。", _ => $"文档内核错误（{code}）。"
})
{
    public int Code { get; } = code;
}
