using Microsoft.UI;
using Windows.Foundation;
using Polyline = Microsoft.UI.Xaml.Shapes.Polyline;

namespace PreviewOn;

public sealed partial class MainWindow
{
    private static Box StrokeBounds(Dot[] points)
    {
        var x = Math.Max(0, points.Min(p => p.X) - .001);
        var y = Math.Max(0, points.Min(p => p.Y) - .001);
        return new(x, y, Math.Min(1, points.Max(p => p.X) + .001) - x,
            Math.Min(1, points.Max(p => p.Y) + .001) - y);
    }

    private async Task FinishStroke(Dot[] view, Grid panel)
    {
        var a = view[0];
        var z = view[^1];
        bool click = Math.Abs(a.X - z.X) * panel.Width < 4 && Math.Abs(a.Y - z.Y) * panel.Height < 4;
        if (tool == Tool.Move)
        {
            if (chosen < 0) return;
            if (click) { PaintSelection(current); return; }
            var box = MovedBounds(a, z);
            ChangeGroup(m => TransformMark(m, box));
            return;
        }
        if (click && tool == Tool.Select)
        {
            var target = Current.Source.LinkAt((int)Current.Page.Offset, Current.ToSource(a));
            var dest = Array.FindIndex(book!.Sheets, s => s.Page.Source == Current.Page.Source && s.Page.Offset == target);
            if (dest >= 0) Navigate(dest);
            return;
        }
        if (!Writable && tool != Tool.Select) return;
        var points = view.Select(Current.ToSource).ToArray();
        if (tool is Tool.Ink or Tool.Line or Tool.Arrow)
        {
            if (tool != Tool.Ink) points = [points[0], points[^1]];
            if (click && points.Length == 2) return;
            AppendMarks(new Mark((Kind)tool, StrokeBounds(points), inkColor, Weight, Points: points));
            return;
        }
        if (click && tool is Tool.Text or Tool.Note)
        {
            a = new(Math.Min(a.X, .65), Math.Min(a.Y, .84));
            z = new(a.X + .34, a.Y + .15);
        }
        if (Math.Abs(a.X - z.X) < .0001 || Math.Abs(a.Y - z.Y) < .0001) return;
        var rect = Current.Selection(a, z);
        if (tool == Tool.Crop) { EditBook(k => k.Crop(current, rect)); SetTool(Tool.Select); return; }
        if (tool is Tool.Select or Tool.Highlight or Tool.Underline or Tool.StrikeOut)
        {
            var sheet = Current;
            var action = tool;
            var hit = await Task.Run(() => TextLayer.Read(sheet).Select(rect));
            if (closed || !ReferenceEquals(Current, sheet) || action != tool) return;
            if (action == Tool.Select)
            {
                if (hit.Boxes.Length > 0) ShowText(hit);
                else { selection = [rect]; PaintSelection(current); }
            }
            else
            {
                Box[] boxes = hit.Boxes.Length > 0 ? hit.Boxes : [rect];
                AppendMarks(boxes.Select(b => new Mark((Kind)action, b, inkColor, Weight)).ToArray());
            }
            return;
        }
        var text = "";
        if (tool is Tool.Text or Tool.Note)
        {
            var field = new TextBox { PlaceholderText = "输入内容", AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Width = 330, Height = 130 };
            if (await Ask(tool == Tool.Text ? "添加文字" : "添加备注", field, "添加") != ContentDialogResult.Primary ||
                string.IsNullOrWhiteSpace(field.Text)) return;
            text = field.Text;
        }
        Dot[]? vertices = tool == Tool.Polygon
            ? [new(rect.X, rect.Y), new(rect.Right, rect.Y), new(rect.X + rect.Width / 2, rect.Top)] : null;
        AppendMarks(new Mark((Kind)tool, rect, inkColor, Weight, FontSize, text, vertices,
            fill.IsChecked == true ? inkColor | 0x01000000 : 0));
    }

    private async Task Signature()
    {
        var pad = new Canvas { Width = 414, Height = 177, Background = new SolidColorBrush(Colors.White) };
        var strokes = new List<List<Point>>();
        var clear = new Button { Content = "重写" };
        clear.Click += (_, _) => { pad.Children.Clear(); strokes.Clear(); };
        Polyline? line = null;
        Point Clamped(Point p) => new(Math.Clamp(p.X, 0, pad.Width), Math.Clamp(p.Y, 0, pad.Height));
        pad.PointerPressed += (_, e) =>
        {
            if (line != null) return;
            var p = Clamped(e.GetCurrentPoint(pad).Position);
            strokes.Add([p]);
            line = new Polyline { Stroke = BrushFor(inkColor), StrokeThickness = Weight };
            line.Points.Add(p);
            pad.Children.Add(line);
            pad.CapturePointer(e.Pointer);
            e.Handled = true;
        };
        pad.PointerMoved += (_, e) =>
        {
            if (line == null || line.Points.Count >= 16000) return;
            var p = Clamped(e.GetCurrentPoint(pad).Position);
            line.Points.Add(p);
            strokes[^1].Add(p);
        };
        pad.PointerReleased += (_, e) => { line = null; pad.ReleasePointerCapture(e.Pointer); };
        pad.PointerCaptureLost += (_, _) => line = null;
        var content = new StackPanel { Spacing = 10, Children = { pad, clear,
            new TextBlock { Text = "签名作为笔迹插入，可移动和缩放，仅保留在当前文档中。", FontSize = 13 } } };
        var accepted = await Ask("手写签名", content, "插入");
        SetTool(Tool.Move);
        if (accepted != ContentDialogResult.Primary) return;
        var paths = strokes.Where(s => s.Count > 1).Select(s => s.Select(p =>
            Current.ToSource(new(.32 + .36 * p.X / pad.Width, .44 + .13 * p.Y / pad.Height))).ToArray()).ToArray();
        if (paths.Length == 0) return;
        var box = StrokeBounds(paths.SelectMany(s => s).ToArray());
        var first = Current.Marks.Length;
        AppendMarks(paths.Select((path, i) => new Mark(Kind.Signature, box, inkColor, Weight,
            Points: path, Traits: i == 0 ? 0 : Mark.Continuation)).ToArray());
        ChooseMark(first);
    }
}
