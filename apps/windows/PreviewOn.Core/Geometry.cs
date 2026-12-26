using System.Drawing;
using PreviewOn.Kernel;

namespace PreviewOn.Core;

// Box/Dot are bottom-left source units. Screen and view coordinates start at top left.
public readonly record struct Geometry(Box Media, uint Intrinsic, int Annotations)
{
    public double Width => Media.Width;
    public double Height => Media.Height;
    public PointF Pdf(Dot p) => new((float)(Media.X + p.X * Width), (float)(Media.Y + p.Y * Height));
    public Box Normalize(double l, double b, double r, double t) =>
        new((l - Media.X) / Width, (b - Media.Y) / Height, (r - l) / Width, (t - b) / Height);
}

public sealed record Sheet(Input Source, Page Page, Style Style, Mark[] Marks)
{
    public Geometry Geometry => Source.Info((int)Page.Offset);
    public uint Rotation => (Geometry.Intrinsic + Page.Turns) % 4;
    public SizeF Size
    {
        get
        {
            var size = Source.Sizes[Page.Offset];
            if (Page.Crop != Box.Full)
            {
                var g = Geometry;
                size = new((float)(g.Width * Page.Crop.Width), (float)(g.Height * Page.Crop.Height));
                if ((g.Intrinsic & 1) != 0) size = new(size.Height, size.Width);
            }
            return (Page.Turns & 1) == 0 ? size : new(size.Height, size.Width);
        }
    }

    public static Dot Rotate(Dot p, uint turns) => (turns % 4) switch
    {
        1 => new(p.Y, 1 - p.X), 2 => new(1 - p.X, 1 - p.Y),
        3 => new(1 - p.Y, p.X), _ => p
    };

    public Dot ToView(Dot source)
    {
        var b = Page.Crop;
        var p = Rotate(new((source.X - b.X) / b.Width, (source.Y - b.Y) / b.Height), Rotation);
        return new(p.X, 1 - p.Y);
    }

    public Dot ToSource(Dot view)
    {
        var p = Rotate(new(view.X, 1 - view.Y), 4 - Rotation);
        var b = Page.Crop;
        return new(b.X + b.Width * p.X, b.Y + b.Height * p.Y);
    }

    public Box Selection(Dot a, Dot b) => Session.Map(Page.Crop,
        new(Math.Min(a.X, b.X), 1 - Math.Max(a.Y, b.Y), Math.Abs(b.X - a.X), Math.Abs(b.Y - a.Y)), Rotation);

    public static Box Bounds(Dot a, Dot b) => new(Math.Min(a.X, b.X), Math.Min(a.Y, b.Y),
        Math.Abs(b.X - a.X), Math.Abs(b.Y - a.Y));

    public Box View(Box source) => Bounds(ToView(new(source.X, source.Y)), ToView(new(source.Right, source.Top)));
    public Box RotatedCrop => Bounds(Rotate(new(Page.Crop.X, Page.Crop.Y), Rotation),
        Rotate(new(Page.Crop.Right, Page.Crop.Top), Rotation));
}
