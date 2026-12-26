using Microsoft.UI;
using Windows.Foundation;
using Windows.UI;
using Rectangle = Microsoft.UI.Xaml.Shapes.Rectangle;
using Polyline = Microsoft.UI.Xaml.Shapes.Polyline;

namespace PreviewOn;

public sealed partial class MainWindow
{
    private enum Tool { Select, Highlight, Underline, StrikeOut, Rectangle, Ellipse, Line, Arrow, Ink, Text, Note, Signature, Star, Polygon, Move, Crop }
    private static readonly string[] Labels = ["选择文字", "高亮", "下划线", "删除线", "矩形", "椭圆", "直线", "箭头", "手绘", "文字", "备注", "签名", "星形", "多边形", "移动 / 缩放", "裁剪"];
    private static string KindName(Kind kind) => Labels[(int)kind];
    private readonly ComboBox toolPicker = new() { ItemsSource = Labels, SelectedIndex = 0, MinWidth = 132 };
    private readonly ComboBox weight = new() { ItemsSource = new[] { "1 pt", "2 pt", "4 pt", "6 pt", "10 pt" }, SelectedIndex = 1 };
    private readonly ComboBox size = new() { ItemsSource = new[] { "12", "16", "20", "24", "36", "48", "72" }, SelectedIndex = 2 };
    private readonly CheckBox fill = new() { Content = "填充", MinWidth = 65, FontSize = 13 };
    private readonly Dictionary<uint, Border> colors = [];
    private Tool tool;
    private uint inkColor = 0xE34A3C;
    private string selectedText = "";
    private Box[] selection = [];
    private int chosen = -1;
    private Button erase = null!, applyStyle = null!;
    private readonly List<Dot> track = [];
    private bool resize;
    private uint? pointer;
    private double Weight => new[] { 1, 2, 4, 6, 10 }[weight.SelectedIndex];
    private double FontSize => int.Parse((string)size.SelectedItem);

    private void SetupDrawing()
    {
        Tools.Children.Add(toolPicker);
        AutomationProperties.SetName(toolPicker, "标记工具");
        toolPicker.SelectionChanged += (_, _) =>
        {
            if (toolPicker.SelectedIndex >= 0 && (int)tool != toolPicker.SelectedIndex)
                StartMark((Tool)toolPicker.SelectedIndex);
        };
        ButtonFor(Tools, "\uE7C2", "移动或缩放标记", () => SetTool(Tool.Move));
        ButtonFor(Tools, "\uE7A8", "矩形裁剪", () => SetTool(Tool.Crop));
        ButtonFor(Tools, "\uEDC6", "手绘", () => SetTool(Tool.Ink));
        ButtonFor(Tools, "\uE8D2", "添加文字", () => SetTool(Tool.Text));
        ButtonFor(Tools, "\uE70F", "手写签名", () => StartMark(Tool.Signature));
        Divider(Tools);
        foreach (var (rgb, name) in new (uint, string)[] { (0xFFCF27, "黄色"), (0xE34A3C, "红色"), (0x1476DE, "蓝色"),
                     (0x15A874, "绿色"), (0x915ADB, "紫色"), (0x222222, "黑色"), (0xFFFFFF, "白色") })
        {
            var swatch = new Border { Width = 21, Height = 21, CornerRadius = new(12),
                Background = BrushFor(rgb), BorderBrush = (Brush)Application.Current.Resources["TextFillColorPrimaryBrush"] };
            colors[rgb] = swatch;
            var b = ButtonFor(Tools, "", name, () => SetColor(rgb));
            b.Content = swatch;
            b.Padding = new(1);
            b.MinWidth = 26;
        }
        SetColor(inkColor);
        Divider(Tools);
        Tools.Children.Add(weight);
        Tools.Children.Add(size);
        Tools.Children.Add(fill);
        AutomationProperties.SetName(weight, "线宽");
        AutomationProperties.SetName(size, "字号");
        applyStyle = ButtonFor(Tools, "\uE73E", "应用到选中标记", Restyle);
        erase = ButtonFor(Tools, "\uE74D", "删除选中标记", DeleteMark);
        erase.IsEnabled = applyStyle.IsEnabled = false;
        ButtonFor(Tools, "\uE711", "收起标记工具", ToggleMarkup);
    }

    private static SolidColorBrush BrushFor(uint rgb, byte alpha = 255) =>
        new(Color.FromArgb(alpha, (byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb));

    private void SetColor(uint value)
    {
        inkColor = value;
        foreach (var (color, swatch) in colors) swatch.BorderThickness = new(color == value ? 2 : .3);
    }

    private void ToggleMarkup()
    {
        if (!Writable) return;
        MarkupBar.Visibility = MarkupBar.Visibility == Collapsed ? Visibility.Visible : Collapsed;
        if (MarkupBar.Visibility == Collapsed) SetTool(Tool.Select);
    }

    private void SetTool(Tool value)
    {
        tool = value;
        toolPicker.SelectedIndex = (int)value;
        if (value == Tool.Highlight) SetColor(0xFFCF27);
        else if (inkColor == 0xFFCF27 && value == Tool.Text) SetColor(0x222222);
        ClearSelection();
    }

    private void StartMark(Tool value)
    {
        if (!Writable || busy || inDialog) return;
        MarkupBar.Visibility = Visibility.Visible;
        if (value == Tool.Signature) { _ = Signature(); return; }
        var boxes = selection;
        bool hasText = chosen < 0 && boxes.Length > 0;
        SetTool(value);
        if (hasText && value is Tool.Highlight or Tool.Underline or Tool.StrikeOut)
        {
            AppendMarks(boxes.Select(b => new Mark((Kind)value, b, inkColor, Weight)).ToArray());
            SetTool(Tool.Select);
        }
    }

    private void AppendMarks(params Mark[] marks)
    {
        if (marks.Length == 0) return;
        EditBook(k => k.Splice(current, Current.Marks.Length, 0, marks));
    }

    private void ClearSelection()
    {
        selectedText = "";
        selection = [];
        chosen = -1;
        pointer = null;
        track.Clear();
        if (erase != null) erase.IsEnabled = applyStyle.IsEnabled = false;
        foreach (var page in loaded.Values) ((Canvas)page.Children[1]).Children.Clear();
    }

    private void ChooseMark(int index)
    {
        ClearSelection();
        if (index < 0 || index >= Current.Marks.Length) return;
        while (index > 0 && (Current.Marks[index].Traits & Mark.Continuation) != 0) --index;
        chosen = index;
        var mark = Current.Marks[index];
        SetColor(mark.Color);
        weight.SelectedIndex = Math.Max(0, Array.IndexOf(new double[] { 1, 2, 4, 6, 10 }, mark.Weight));
        size.SelectedIndex = Math.Max(0, Array.IndexOf(new double[] { 12, 16, 20, 24, 36, 48, 72 }, mark.Size));
        fill.IsChecked = mark.Fill != 0;
        erase.IsEnabled = applyStyle.IsEnabled = true;
        selection = [mark.Bounds];
        PaintSelection(current);
    }

    private int GroupLength()
    {
        int end = chosen + 1;
        while (end < Current.Marks.Length && (Current.Marks[end].Traits & Mark.Continuation) != 0) ++end;
        return end - chosen;
    }

    private void ChangeGroup(Func<Mark, Mark> transform)
    {
        if (chosen < 0) return;
        int length = GroupLength();
        var marks = Current.Marks.Skip(chosen).Take(length).Select(transform).ToArray();
        EditBook(k => k.Splice(current, chosen, length, marks));
    }

    private void DeleteMark()
    {
        if (chosen >= 0) EditBook(k => k.Splice(current, chosen, GroupLength()));
    }

    private void Restyle() => ChangeGroup(m => m with
    {
        Color = inkColor, Weight = Weight, Size = FontSize, Fill = fill.IsChecked == true ? inkColor | 0x01000000 : 0
    });

    private void PaintSelection(int index)
    {
        if (!loaded.TryGetValue(index, out var grid) || index != current) return;
        var overlay = (Canvas)grid.Children[1];
        overlay.Children.Clear();
        foreach (var b in selection) DrawBox(overlay, Current.View(b), grid.Width, grid.Height, chosen >= 0);
    }

    private static void DrawBox(Canvas canvas, Box view, double w, double h, bool handle)
    {
        var box = new Rectangle { Width = view.Width * w, Height = view.Height * h, StrokeThickness = 1.4,
            Stroke = BrushFor(0x1679DA), Fill = BrushFor(0x3499FF, handle ? (byte)16 : (byte)64) };
        Canvas.SetLeft(box, view.X * w);
        Canvas.SetTop(box, view.Y * h);
        canvas.Children.Add(box);
        if (!handle) return;
        var knob = new Rectangle { Width = 10, Height = 10, Fill = BrushFor(0x1679DA), Stroke = BrushFor(0xffffff) };
        Canvas.SetLeft(knob, view.Right * w - 5);
        Canvas.SetTop(knob, view.Top * h - 5);
        canvas.Children.Add(knob);
    }

    private static Dot Unit(Point p, Grid panel) => new(Math.Clamp(p.X / panel.Width, 0, 1), Math.Clamp(p.Y / panel.Height, 0, 1));

    private void WireDrawing(Grid panel, int index)
    {
        var canvas = (Canvas)panel.Children[1];
        panel.PointerPressed += (_, e) =>
        {
            var pt = e.GetCurrentPoint(panel);
            if (busy || !pt.Properties.IsLeftButtonPressed || pointer != null) return;
            if (e.Pointer.PointerDeviceType == Microsoft.UI.Input.PointerDeviceType.Touch && tool == Tool.Select) return;
            Reader.Focus(FocusState.Pointer);
            if (index != current)
            {
                ClearSelection();
                current = index;
                SelectCurrent();
                UpdateCommands();
            }
            var p = Unit(pt.Position, panel);
            resize = false;
            if (tool == Tool.Move)
            {
                int hit = Array.FindLastIndex(Current.Marks, m => m.Bounds.Contains(Current.ToSource(p)));
                if (chosen >= 0)
                {
                    var v = Current.View(Current.Marks[chosen].Bounds);
                    resize = Math.Abs(v.Right - p.X) * panel.Width < 14 && Math.Abs(v.Top - p.Y) * panel.Height < 14;
                    if (resize) hit = chosen;
                }
                ChooseMark(hit);
            }
            else ClearSelection();
            pointer = e.Pointer.PointerId;
            track.Add(p);
            panel.CapturePointer(e.Pointer);
            e.Handled = true;
        };
        panel.PointerMoved += (_, e) =>
        {
            if (pointer != e.Pointer.PointerId || track.Count == 0) return;
            var p = Unit(e.GetCurrentPoint(panel).Position, panel);
            if (track.Count < 16382) track.Add(p);
            canvas.Children.Clear();
            if (tool is Tool.Ink or Tool.Line or Tool.Arrow)
            {
                var line = new Polyline { Stroke = BrushFor(inkColor), StrokeThickness = Math.Max(1, Weight * panel.Width / Current.Size.Width) };
                foreach (var q in tool == Tool.Ink ? track : new List<Dot> { track[0], p })
                    line.Points.Add(new(q.X * panel.Width, q.Y * panel.Height));
                canvas.Children.Add(line);
            }
            else if (tool == Tool.Move && chosen >= 0)
                DrawBox(canvas, Current.View(MovedBounds(track[0], p)), panel.Width, panel.Height, true);
            else DrawBox(canvas, Sheet.Bounds(track[0], p), panel.Width, panel.Height, false);
            e.Handled = true;
        };
        panel.PointerReleased += async (_, e) =>
        {
            if (pointer != e.Pointer.PointerId || track.Count == 0) return;
            var p = Unit(e.GetCurrentPoint(panel).Position, panel);
            pointer = null;
            panel.ReleasePointerCapture(e.Pointer);
            e.Handled = true;
            track.Add(p);
            var points = track.ToArray();
            track.Clear();
            canvas.Children.Clear();
            try { await FinishStroke(points, panel); }
            catch (Exception ex) { Message(ex.Message, true); }
        };
        panel.PointerCaptureLost += (_, e) =>
        {
            if (pointer == e.Pointer.PointerId) { pointer = null; track.Clear(); PaintSelection(index); }
        };
    }

    private Box MovedBounds(Dot first, Dot last)
    {
        var b = Current.Marks[chosen].Bounds;
        if (resize)
        {
            var view = Current.View(b);
            var origin = Current.ToSource(new(view.X, view.Y));
            if (last.X <= view.X + .005 || last.Y <= view.Y + .005) return b;
            return Sheet.Bounds(origin, Current.ToSource(last));
        }
        var a = Current.ToSource(first);
        var z = Current.ToSource(last);
        return b with { X = Math.Clamp(b.X + z.X - a.X, 0, Math.Max(0, 1 - b.Width)),
            Y = Math.Clamp(b.Y + z.Y - a.Y, 0, Math.Max(0, 1 - b.Height)) };
    }

    private static Mark TransformMark(Mark mark, Box next)
    {
        var b = mark.Bounds;
        return mark with { Bounds = next, Points = mark.Points?.Select(p => new Dot(
            next.X + (p.X - b.X) * next.Width / b.Width, next.Y + (p.Y - b.Y) * next.Height / b.Height)).ToArray() };
    }
}
