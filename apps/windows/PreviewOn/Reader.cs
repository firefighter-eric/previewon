using Windows.Foundation;
using Microsoft.UI;
using Microsoft.UI.Xaml.Controls.Primitives;
using System.Runtime.InteropServices.WindowsRuntime;
using Windows.ApplicationModel.DataTransfer;
using Microsoft.UI.Windowing;

namespace PreviewOn;

public sealed record Thumb(int Index, Sheet Sheet, double Width)
{
    public double Height => Math.Clamp((Width - 62) * Sheet.Size.Height / Sheet.Size.Width, 50, 262);
    public string Label => (Sheet.Style.Bookmarked == 1 ? "★   " : "") + (Index + 1);
    public override string ToString() => $"第 {Index + 1} 页";
}

public sealed partial class MainWindow
{
    private enum Reading { Continuous, Single, Spread }
    private enum Fit { Width, Page, Custom }
    private Reading mode;
    private Fit fit;
    private double scale = 1, sideWidth = 208;
    private bool sideShown = true;
    private Rect[] positions = [];
    private readonly Dictionary<int, Grid> loaded = [];
    private readonly Stack<int> back = new(), forward = new();
    private readonly SemaphoreSlim rendering = new(2);
    private CancellationTokenSource work = new();
    private int layoutVersion;
    private bool jumping;
    private readonly DispatcherTimer slides = new() { Interval = TimeSpan.FromSeconds(5) };
    private int[]? dragging;

    private void SetupReader()
    {
        Thumbs.SelectionChanged += (_, e) =>
        {
            if (updating || book == null) return;
            if (e.AddedItems.LastOrDefault() is Thumb item) Navigate(item.Index, true, false);
            else if (Thumbs.SelectedItem is Thumb selected) Navigate(selected.Index, true, false);
        };
        Thumbs.DragItemsStarting += (_, e) =>
        {
            if (!Writable || busy) { e.Cancel = true; return; }
            dragging = e.Items.Cast<Thumb>().Select(t => t.Index).Order().ToArray();
            e.Data.RequestedOperation = DataPackageOperation.Move;
            e.Data.SetText("PreviewOn");
        };
        Thumbs.DragItemsCompleted += (_, _) => dragging = null;
        Thumbs.DragOver += (_, e) =>
        {
            if (dragging == null) return;
            e.AcceptedOperation = DataPackageOperation.Move;
            e.DragUIOverride.Caption = $"移动到第 {DropPosition(e) + 1} 页";
            e.Handled = true;
        };
        Thumbs.Drop += (_, e) =>
        {
            if (dragging is not { Length: > 0 } moving) return;
            e.Handled = true;
            int at = DropPosition(e);
            dragging = null;
            DispatcherQueue.TryEnqueue(() => EditBook(k => k.Batch(Edit.Move, moving, at), true));
        };
        Thumbs.RightTapped += (_, e) =>
        {
            if (FindThumb(e.OriginalSource) is { Content: Thumb t } && !Thumbs.SelectedItems.Contains(t))
                Thumbs.SelectedIndex = t.Index;
        };
        Splitter.ManipulationDelta += (_, e) =>
        {
            sideWidth = Math.Clamp(sideWidth + e.Delta.Translation.X, 160, 350);
            SideColumn.Width = new GridLength(sideWidth);
        };
        Splitter.ManipulationCompleted += (_, _) =>
        {
            if (book != null) Reload(current, Selected.Select(i => book.Sheets[i].Page.Id).ToHashSet());
        };
        Reader.SizeChanged += (_, _) => LayoutPages(true);
        Reader.ViewChanged += (_, e) =>
        {
            if (closed || book == null || positions.Length == 0) return;
            if (Math.Abs(Reader.ZoomFactor - 1) > .001)
            {
                if (!e.IsIntermediate) CommitGesture();
                return;
            }
            PaintVisible();
            if (jumping || mode == Reading.Single) return;
            var pos = Reader.VerticalOffset + Reader.ViewportHeight * .34;
            int next = FirstAt(pos);
            if (next == current || mode == Reading.Spread && current / 2 == next / 2) return;
            current = next;
            ClearSelection();
            SelectCurrent();
            UpdateCommands();
            ShowBadge();
        };
        Reader.AddHandler(UIElement.PointerWheelChangedEvent, new PointerEventHandler((_, e) =>
        {
            int delta = e.GetCurrentPoint(Reader).Properties.MouseWheelDelta;
            if (!Down(VirtualKey.Control) && mode == Reading.Single && Reader.ScrollableHeight < 1 && delta != 0)
            {
                Navigate(current + (delta > 0 ? -1 : 1));
                e.Handled = true;
            }
        }), true);
        SideMode.SelectionChanged += (_, _) => RefreshSide();
        Results.ItemClick += (_, e) => { if (e.ClickedItem is NavigationRow row) Invoke(row.Open); };
        Search.TextChanged += (_, _) => StartSearch(true);
        Search.LostFocus += (_, _) => Responsive();
        Search.KeyDown += (_, e) =>
        {
            if (e.Key == VirtualKey.Enter) { NextMatch(Down(VirtualKey.Shift) ? -1 : 1); e.Handled = true; }
            if (e.Key == VirtualKey.Escape) { Search.Text = ""; Reader.Focus(FocusState.Programmatic); e.Handled = true; }
        };
        slides.Tick += (_, _) => { if (current + 1 < book?.Sheets.Length) Navigate(current + 1); else StopSlideShow(); };
    }

    private static ListViewItem? FindThumb(object? item)
    {
        var target = item as DependencyObject;
        while (target != null && target is not ListViewItem) target = VisualTreeHelper.GetParent(target);
        return target as ListViewItem;
    }

    private int DropPosition(DragEventArgs e)
    {
        var at = Thumbs.Items.Count;
        if (FindThumb(e.OriginalSource) is { Content: Thumb t } row)
            at = t.Index + (e.GetPosition(row).Y > row.ActualHeight / 2 ? 1 : 0);
        return at - dragging!.Count(i => i < at);
    }

    private void CancelWork()
    {
        work.Cancel();
        work.Dispose();
        work = new();
        searchToken?.Cancel();
        hits.Clear();
        foundIndex = -1;
    }

    private void ResetHistory() { back.Clear(); forward.Clear(); }
    private void History(bool previous)
    {
        var stack = previous ? back : forward;
        if (stack.Count == 0) return;
        (previous ? forward : back).Push(current);
        Navigate(stack.Pop(), false);
    }

    private void ShowSide(bool show)
    {
        sideShown = show;
        Sidebar.Visibility = show ? Visibility.Visible : Collapsed;
        SideColumn.Width = new GridLength(show ? sideWidth : 0);
    }

    private void SelectCurrent()
    {
        updating = true;
        Thumbs.SelectedIndex = current;
        if (Thumbs.SelectedItem != null) Thumbs.ScrollIntoView(Thumbs.SelectedItem);
        updating = false;
    }

    private void Navigate(int index, bool remember = true, bool select = true)
    {
        if (book == null) return;
        index = Math.Clamp(index, 0, book.Sheets.Length - 1);
        if (current != index)
        {
            if (remember) { back.Push(current); forward.Clear(); }
            ClearSelection();
            current = index;
            if (mode == Reading.Single) LayoutPages();
        }
        if (select) SelectCurrent();
        Jump();
        UpdateCommands();
        ShowBadge();
    }

    private void Jump(double fraction = 0, double? x = null)
    {
        if (current >= positions.Length) return;
        jumping = true;
        int version = ++layoutVersion;
        DispatcherQueue.TryEnqueue(() =>
        {
            if (version != layoutVersion || closed) return;
            var r = positions[current];
            Reader.ChangeView(x ?? Math.Max(0, r.X - 16), Math.Max(0, r.Y - 14 + r.Height * fraction), null, true);
            PaintVisible();
            DispatcherQueue.TryEnqueue(() => { if (version == layoutVersion) jumping = false; });
        });
    }

    private void ShowBadge()
    {
        BadgeText.Text = $"{current + 1}  /  {book!.Sheets.Length}";
        PageBadge.Visibility = Visibility.Visible;
        badgeTimer.Stop();
        badgeTimer.Start();
    }

    private void Zoom(double factor)
    {
        if (book == null) return;
        var actual = current < positions.Length ? positions[current].Width / Current.Size.Width : scale;
        SetScale(actual * factor);
    }

    private void SetScale(double value)
    {
        fit = Fit.Custom;
        scale = Math.Clamp(value, .1, 8);
        LayoutPages(true);
    }

    // Let the compositor handle a live pinch, then re-render at the final
    // resolution, anchoring the same point in the middle of the viewport.
    private void CommitGesture()
    {
        var zoom = Reader.ZoomFactor;
        var centerX = Reader.ViewportWidth / 2;
        var centerY = Reader.ViewportHeight / 2;
        var docY = (Reader.VerticalOffset + centerY) / zoom;
        var index = FirstAt(docY);
        if (mode == Reading.Spread && current / 2 == index / 2) index = current;
        var r = positions[index];
        if (r.Width < 1 || r.Height < 1) return;
        double fx = ((Reader.HorizontalOffset + centerX) / zoom - r.X) / r.Width;
        double fy = (docY - r.Y) / r.Height;
        if (current != index) { current = index; ClearSelection(); SelectCurrent(); }
        scale = Math.Clamp(r.Width * zoom / Current.Size.Width, .1, 8);
        fit = Fit.Custom;
        jumping = true;
        Reader.ChangeView(null, null, 1f, true);
        LayoutPages();
        var next = positions[current];
        Jump(fy - (centerY - 14) / next.Height, Math.Max(0, next.X + fx * next.Width - centerX));
    }

    private void SetView(Reading reading, Fit sizing)
    {
        mode = reading;
        fit = sizing;
        LayoutPages(true);
    }

    private void LayoutPages(bool keep = false)
    {
        if (closed || book == null || Reader.ActualWidth < 30 || Reader.ActualHeight < 30) return;
        var old = current < positions.Length ? positions[current] : default;
        var ratio = old.Height > 0 ? Math.Max(0, (Reader.VerticalOffset + 14 - old.Y) / old.Height) : 0;
        var sheets = book.Sheets;
        var w = Reader.ActualWidth;
        var h = Reader.ActualHeight;
        var cols = mode == Reading.Spread ? 2 : 1;
        var available = Math.Max(20, (w - 36 - (cols - 1) * 12) / cols);
        var basis = Current.Size;
        if (fit != Fit.Custom)
            scale = Math.Max(.001, Math.Min(available / basis.Width,
                fit == Fit.Page ? Math.Max(20, h - 32) / basis.Height : double.MaxValue));
        positions = new Rect[sheets.Length];
        double y = 14, maxWidth = w;
        int start = mode == Reading.Single ? current : 0;
        int end = mode == Reading.Single ? current + 1 : sheets.Length;
        for (int i = start; i < end; i += cols)
        {
            double line = 0, rowHeight = 0;
            for (int j = i; j < Math.Min(i + cols, end); j++)
            {
                var size = sheets[j].Size;
                double s = fit == Fit.Custom ? scale : Math.Min(available / size.Width,
                    fit == Fit.Page ? Math.Max(20, h - 32) / size.Height : double.MaxValue);
                double pw = Math.Max(1, Math.Round(size.Width * s));
                double ph = Math.Max(1, Math.Round(size.Height * s));
                positions[j] = new Rect(line, y, pw, ph);
                line += pw + 12;
                rowHeight = Math.Max(rowHeight, ph);
            }
            line -= 12;
            maxWidth = Math.Max(maxWidth, line + 36);
            for (int j = i; j < Math.Min(i + cols, end); j++)
            {
                var r = positions[j];
                positions[j] = new Rect(r.X - line / 2, r.Y, r.Width, r.Height);
            }
            y += rowHeight + 14;
        }
        for (int j = start; j < end; j++)
        {
            var r = positions[j];
            positions[j] = new Rect(Math.Round(r.X + maxWidth / 2), r.Y + Math.Max(0, (h - y) / 2), r.Width, r.Height);
        }
        Paper.Width = maxWidth;
        Paper.Height = Math.Max(h, y);
        Paper.Children.Clear();
        loaded.Clear();
        if (keep) Jump(ratio);
        PaintVisible();
        UpdateCommands();
    }

    private int FirstAt(double y)
    {
        if (mode == Reading.Single) return current;
        int lo = 0, hi = positions.Length - 1;
        while (lo < hi)
        {
            int mid = (lo + hi + 1) / 2;
            if (positions[mid].Y <= y) lo = mid; else hi = mid - 1;
        }
        return mode == Reading.Spread ? lo / 2 * 2 : lo;
    }

    private void PaintVisible()
    {
        if (book == null || positions.Length == 0 || closed) return;
        int start = FirstAt(Reader.VerticalOffset - 250);
        int end = Math.Min(positions.Length, FirstAt(Reader.VerticalOffset + Reader.ActualHeight + 250) + (mode == Reading.Spread ? 2 : 1));
        foreach (var i in loaded.Keys.ToArray())
        {
            if (i >= start && i < end) continue;
            Paper.Children.Remove(loaded[i]);
            loaded.Remove(i);
        }
        for (int i = start; i < end; i++)
        {
            if (loaded.ContainsKey(i)) continue;
            var r = positions[i];
            var image = new Image { Stretch = Stretch.Fill };
            var overlay = new Canvas { IsHitTestVisible = false };
            var panel = new Grid
            {
                Width = r.Width, Height = r.Height, Background = new SolidColorBrush(Colors.White),
                Children = { image, overlay }, Tag = i,
                Clip = new RectangleGeometry { Rect = new Rect(0, 0, r.Width, r.Height) }
            };
            Canvas.SetLeft(panel, r.X);
            Canvas.SetTop(panel, r.Y);
            AutomationProperties.SetName(panel, $"第 {i + 1} 页");
            loaded.Add(i, panel);
            Paper.Children.Add(panel);
            WireDrawing(panel, i);
            PaintSelection(i);
            int edge = (int)Math.Clamp(Math.Max(r.Width, r.Height) * Root.XamlRoot.RasterizationScale, 32, 5000);
            _ = LoadImage(image, book.Sheets[i], edge, panel);
        }
    }

    private async Task LoadImage(Image image, Sheet sheet, int edge, object key)
    {
        var token = work.Token;
        image.Tag = key;
        bool Valid() => !closed && !token.IsCancellationRequested && ReferenceEquals(image.Tag, key) &&
            (key is Grid g ? loaded.GetValueOrDefault((int)g.Tag) == g : image.DataContext == key);
        try
        {
            await rendering.WaitAsync(token);
            Pixels frame;
            try
            {
                if (!Valid()) return;
                frame = await Task.Run(() => Raster.Display(sheet, edge), token);
            }
            finally { rendering.Release(); }
            if (Valid()) image.Source = Bitmap(frame);
        }
        catch (OperationCanceledException) { }
        catch (Exception e) { if (Valid()) Message($"页面显示失败。{e.Message}", true); }
    }

    internal static WriteableBitmap Bitmap(Pixels frame)
    {
        var bitmap = new WriteableBitmap(frame.Width, frame.Height);
        using var buffer = bitmap.PixelBuffer.AsStream();
        buffer.Write(frame.Bytes);
        bitmap.Invalidate();
        return bitmap;
    }

    private void ThumbnailLoaded(object sender, RoutedEventArgs args) => LoadThumbnail((Image)sender);
    private void ThumbnailChanged(FrameworkElement sender, DataContextChangedEventArgs args) => LoadThumbnail((Image)sender);
    private void LoadThumbnail(Image image)
    {
        if (image.DataContext is not Thumb item || ReferenceEquals(image.Tag, item)) return;
        image.Source = null;
        _ = LoadImage(image, item.Sheet, 340, item);
    }

    private void StopSlideShow() => slides.Stop();
    private void Fullscreen(bool play = false)
    {
        bool enter = AppWindow.Presenter.Kind != AppWindowPresenterKind.FullScreen;
        AppWindow.SetPresenter(enter ? AppWindowPresenterKind.FullScreen : AppWindowPresenterKind.Default);
        Caption.Visibility = Toolbar.Visibility = enter ? Collapsed : Visibility.Visible;
        ShowSide(!enter);
        MarkupBar.Visibility = Collapsed;
        if (enter) SetView(Reading.Single, Fit.Page);
        if (enter && play) slides.Start(); else StopSlideShow();
    }
}
