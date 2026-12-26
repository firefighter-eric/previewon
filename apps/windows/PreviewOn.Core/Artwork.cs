using System.Drawing;
using System.Drawing.Drawing2D;
using System.Globalization;
using System.Text;
using PreviewOn.Kernel;

namespace PreviewOn.Core;

// One path in original page points drives both the screen and the PDF appearance.
// Text is outlined for portable CJK rendering. Its Unicode value is kept in Contents.
internal static class Artwork
{
    internal static Color ColorOf(uint rgb, int alpha = 255) => Color.FromArgb(alpha, (int)(rgb >> 16) & 255,
        (int)(rgb >> 8) & 255, (int)rgb & 255);

    private static GraphicsPath PathFor(Mark m, Geometry g)
    {
        var path = new GraphicsPath(FillMode.Winding);
        PointF Point(Dot p) => new((float)(p.X * g.Width), (float)((1 - p.Y) * g.Height));
        var b = m.Bounds;
        var r = new RectangleF(Point(new(b.X, b.Top)), new SizeF((float)(b.Width * g.Width), (float)(b.Height * g.Height)));
        var points = m.Points?.Select(Point).ToArray() ?? [];
        switch (m.Kind)
        {
            case Kind.Highlight:
            case Kind.Rectangle: path.AddRectangle(r); break;
            case Kind.Ellipse: path.AddEllipse(r); break;
            case Kind.Underline: path.AddLine(r.Left, r.Bottom, r.Right, r.Bottom); break;
            case Kind.StrikeOut: path.AddLine(r.Left, r.Top + r.Height / 2, r.Right, r.Top + r.Height / 2); break;
            case Kind.Arrow:
                var a = points[0];
                var z = points[1];
                path.AddLine(a, z);
                double angle = Math.Atan2(z.Y - a.Y, z.X - a.X);
                foreach (var d in new[] { -.5, .5 })
                {
                    path.StartFigure();
                    path.AddLine(z, new PointF(z.X - (float)(Math.Cos(angle + d) * m.Weight * 6),
                        z.Y - (float)(Math.Sin(angle + d) * m.Weight * 6)));
                }
                break;
            case Kind.Ink:
            case Kind.Signature:
            case Kind.Line: path.AddLines(points); break;
            case Kind.Polygon: path.AddPolygon(points); break;
            case Kind.Star:
                path.AddPolygon(Enumerable.Range(0, 10).Select(i =>
                {
                    var s = i % 2 == 0 ? .5 : .21;
                    return new PointF((float)(r.Left + r.Width * (.5 + s * Math.Sin(i * Math.PI / 5))),
                        (float)(r.Top + r.Height * (.5 - s * Math.Cos(i * Math.PI / 5))));
                }).ToArray());
                break;
            case Kind.Text:
            case Kind.Note:
                using (var font = new Font("Microsoft YaHei UI", (float)m.Size, (FontStyle)(m.Traits & 3), GraphicsUnit.Pixel))
                using (var format = new StringFormat { Alignment = (StringAlignment)((m.Traits >> 2) & 3), FormatFlags = StringFormatFlags.NoClip })
                    path.AddString(m.Text, font.FontFamily, (int)font.Style, (float)m.Size, r, format);
                break;
        }
        return path;
    }

    private static bool Solid(Mark m) => m.Kind is Kind.Highlight or Kind.Text or Kind.Note;

    internal static void Draw(Graphics graphics, Sheet sheet, int width, int height)
    {
        graphics.SmoothingMode = SmoothingMode.AntiAlias;
        var geometry = sheet.Geometry;
        PointF Screen(Dot p)
        {
            var q = sheet.ToView(p);
            return new((float)(q.X * width), (float)(q.Y * height));
        }
        using var matrix = new Matrix(new RectangleF(0, 0, (float)geometry.Width, (float)geometry.Height),
            new PointF[] { Screen(new(0, 1)), Screen(new(1, 1)), Screen(new(0, 0)) });
        graphics.Transform = matrix;
        foreach (var m in sheet.Marks)
        {
            using var path = PathFor(m, geometry);
            if (Solid(m) || m.Fill != 0)
            {
                using var brush = new SolidBrush(ColorOf(Solid(m) ? m.Color : m.Fill, m.Kind == Kind.Highlight ? 92 : 255));
                graphics.FillPath(brush, path);
            }
            if (!Solid(m))
            {
                using var pen = new Pen(ColorOf(m.Color), (float)m.Weight) { LineJoin = LineJoin.Round, StartCap = LineCap.Round, EndCap = LineCap.Round };
                graphics.DrawPath(pen, path);
            }
        }
    }

    internal static string Appearance(IEnumerable<Mark> marks, Geometry geometry, out RectangleF bounds)
    {
        static string N(double value) => value.ToString("0.####", CultureInfo.InvariantCulture);
        static string Rgb(uint c) => $"{N((c >> 16 & 255) / 255d)} {N((c >> 8 & 255) / 255d)} {N((c & 255) / 255d)}";
        var result = new StringBuilder();
        bounds = RectangleF.Empty;
        using var flip = new Matrix(1, 0, 0, -1, (float)geometry.Media.X, (float)geometry.Media.Top);
        foreach (var m in marks)
        {
            using var path = PathFor(m, geometry);
            if (path.PointCount == 0) throw new InvalidDataException("文字或标记无法绘制，请调整选区。");
            path.Transform(flip);
            var rect = path.GetBounds();
            rect.Inflate((float)m.Weight, (float)m.Weight);
            bounds = bounds.IsEmpty ? rect : RectangleF.Union(bounds, rect);
            result.Append($"q 1 J 1 j {N(m.Weight)} w {Rgb(m.Color)} RG {Rgb(Solid(m) ? m.Color : m.Fill)} rg\n");
            var points = path.PathPoints;
            var types = path.PathTypes;
            string P(int i) => $"{N(points[i].X)} {N(points[i].Y)}";
            for (var i = 0; i < points.Length; i++)
            {
                switch (types[i] & 7)
                {
                    case 0: result.Append(P(i)).Append(" m\n"); break;
                    case 1: result.Append(P(i)).Append(" l\n"); break;
                    case 3: result.Append($"{P(i)} {P(i + 1)} {P(i + 2)} c\n"); i += 2; break;
                }
                if ((types[i] & 128) != 0) result.Append("h\n");
            }
            result.Append(Solid(m) ? "f" : m.Fill != 0 ? "B" : "S").Append(" Q\n");
        }
        return result.ToString();
    }
}
