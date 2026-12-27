using Microsoft.UI.Windowing;
using WinRT.Interop;

namespace PreviewOn;

public sealed partial class PreviewWindow : Window
{
    private readonly string[] files;
    private readonly nint origin;
    private int file, page, generation, pages;
    private Book? book;
    private CancellationTokenSource? loading;
    private Task<bool>? openingPress;
    private bool closed, active, rendering;
    private int PreviewEdge => Math.Clamp(Math.Max(AppWindow.Size.Width, AppWindow.Size.Height) * 2, 1024, 3000);
    internal bool Ready => Picture.Source != null && !Spinner.IsActive;
    internal int PageIndex => page;

    internal PreviewWindow(string[] paths, nint explorer)
    {
        files = paths;
        origin = explorer;
        InitializeComponent();
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(Header);
        SystemBackdrop = new MicaBackdrop();
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "PreviewOn.ico"));
        var id = explorer != 0 ? Microsoft.UI.Win32Interop.GetWindowIdFromWindow(explorer) : AppWindow.Id;
        var area = DisplayArea.GetFromWindowId(id, DisplayAreaFallback.Primary).WorkArea;
        int w = Math.Min(1200, area.Width * 4 / 5), h = Math.Min(960, area.Height * 4 / 5);
        AppWindow.MoveAndResize(new(area.X + (area.Width - w) / 2, area.Y + (area.Height - h) / 2, w, h));
        Panel.PreviewKeyDown += Key;
        Previous.Click += (_, _) => Turn(-1);
        Next.Click += (_, _) => Turn(1);
        Open.Click += (_, _) => EditFile();
        Stage.PointerWheelChanged += (_, e) =>
        {
            int delta = e.GetCurrentPoint(Stage).Properties.MouseWheelDelta;
            if (delta == 0) return;
            Turn(-Math.Sign(delta));
            e.Handled = true;
        };
        Activated += (_, e) =>
        {
            if (e.WindowActivationState != WindowActivationState.Deactivated) active = true;
            else if (active && !closed && origin != 0)
            {
                active = false;
                DispatcherQueue.TryEnqueue(() => { if (!active && !closed) Close(); });
            }
        };
        Closed += (_, _) =>
        {
            closed = true;
            ++generation;
            loading?.Cancel();
            book?.Dispose();
            book = null;
            Picture.Source = null;
        };
    }

    internal void Show(Task<bool>? held = null)
    {
        openingPress = held;
        Activate();
        QuickLook.SetForegroundWindow(WindowNative.GetWindowHandle(this));
        Panel.Focus(FocusState.Programmatic);
        _ = LoadFile(0);
        if (held != null) _ = OnRelease(held);
    }

    private async Task OnRelease(Task<bool> held)
    {
        if (!await held || closed) return;
        if (active) Dismiss(); else Close();
    }

    private void Dismiss()
    {
        if (closed) return;
        Close();
        if (origin != 0) QuickLook.SetForegroundWindow(origin);
    }

    internal async Task LoadFile(int index)
    {
        if (closed || index < 0 || index >= files.Length) return;
        int request = ++generation;
        loading?.Cancel();
        using var load = new CancellationTokenSource();
        loading = load;
        file = index;
        page = pages = 0;
        book?.Dispose();
        book = null;
        Picture.Source = null;
        Status.Text = "";
        Spinner.IsActive = true;
        FileTitle.Text = Path.GetFileName(files[file]);
        Title = FileTitle.Text + " — 快速预览";
        Hint.Text = files.Length == 1 ? "空格或 Esc 关闭" :
            $"文件 {file + 1} / {files.Length}    ← → 切换文件    空格关闭";
        UpdatePager();
        var path = files[file];
        Input? source = null;
        try
        {
            int edge = PreviewEdge;
            var image = await Task.Run(() => Input.PreviewImage(path, edge, load.Token), load.Token);
            if (closed || request != generation) return;
            if (image is { } pixels)
            {
                Picture.Source = MainWindow.Bitmap(pixels);
                pages = 1;
                UpdatePager();
                Spinner.IsActive = false;
                return;
            }
            source = await Task.Run(() => Input.Open(path), load.Token);
            if (closed || request != generation) return;
            book = new Book([source]);
            source = null;
            pages = book.Sheets.Length;
            UpdatePager();
            await Draw();
        }
        catch (Exception e)
        {
            if (closed || request != generation) return;
            Spinner.IsActive = false;
            Status.Text = e is PasswordRequired ? "此文件需要密码。请按 Enter 在 PreviewOn 中打开。" :
                $"暂时无法预览此文件。\n{e.Message}";
        }
        finally
        {
            if (loading == load) loading = null;
            source?.Dispose();
        }
    }

    private void UpdatePager()
    {
        Position.Text = pages == 0 ? "" : $"{page + 1} / {pages}";
        Previous.Visibility = Next.Visibility = pages > 1 ? Visibility.Visible : Collapsed;
        Previous.IsEnabled = page > 0;
        Next.IsEnabled = page + 1 < pages;
    }

    internal void Turn(int direction)
    {
        int target = page + direction;
        if (book == null || target < 0 || target >= pages) return;
        page = target;
        ++generation;
        UpdatePager();
        _ = Draw();
    }

    private async Task Draw()
    {
        if (rendering) return;
        rendering = true;
        try
        {
            while (!closed && book != null)
            {
                int request = generation;
                var sheet = book.Sheets[page];
                Spinner.IsActive = true;
                Status.Text = "";
                try
                {
                    int edge = PreviewEdge;
                    var pixels = await Task.Run(() => Raster.Display(sheet, edge));
                    if (request != generation) continue;
                    Picture.Source = MainWindow.Bitmap(pixels);
                }
                catch (Exception e)
                {
                    if (request != generation) continue;
                    Picture.Source = null;
                    Status.Text = $"无法显示此页。\n{e.Message}";
                }
                Spinner.IsActive = false;
                break;
            }
        }
        finally { rendering = false; }
    }

    private void Key(object sender, KeyRoutedEventArgs e)
    {
        if (closed) return;
        switch (e.Key)
        {
            case VirtualKey.Space:
                e.Handled = true;
                if (!e.KeyStatus.WasKeyDown && openingPress?.IsCompleted != false) Dismiss();
                break;
            case VirtualKey.Escape:
                e.Handled = true;
                Dismiss();
                break;
            case VirtualKey.Enter:
                e.Handled = true;
                EditFile();
                break;
            case VirtualKey.Left:
            case VirtualKey.Right:
                int delta = e.Key == VirtualKey.Left ? -1 : 1;
                if (files.Length > 1) _ = LoadFile(file + delta);
                else Turn(delta);
                e.Handled = true;
                break;
            case VirtualKey.Up:
            case VirtualKey.PageUp:
                Turn(-1);
                e.Handled = true;
                break;
            case VirtualKey.Down:
            case VirtualKey.PageDown:
                Turn(1);
                e.Handled = true;
                break;
        }
    }

    private void EditFile()
    {
        if (closed) return;
        App.OpenWindow([files[file]]);
        if (!closed) Close();
    }
}
