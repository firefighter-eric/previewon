using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Windows.UI.Core;
using WinRT.Interop;

namespace PreviewOn;

public sealed partial class MainWindow : Window
{
    private Book? book;
    private int current;
    private bool closing, closed, busy, updating, inDialog;
    private bool started;
    private new Sheet Current => book!.Sheets[current];
    private bool Writable => book is { Restriction: null };
    private int[] Selected => Thumbs.SelectedItems.Cast<Thumb>().Select(t => t.Index).Order().ToArray() is { Length: > 0 } s ? s : [current];
    private readonly DispatcherTimer noticeTimer = new() { Interval = TimeSpan.FromSeconds(4) };
    private readonly DispatcherTimer badgeTimer = new() { Interval = TimeSpan.FromSeconds(1.4) };
    private nint Hwnd => WindowNative.GetWindowHandle(this);

    public MainWindow(string[] files)
    {
        InitializeComponent();
        Title = "PreviewOn";
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(Caption);
        SystemBackdrop = new MicaBackdrop();
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "PreviewOn.ico"));
        var work = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        var width = Math.Min(work.Width - 48, 1360);
        var height = Math.Min(work.Height - 56, 920);
        AppWindow.MoveAndResize(new(work.X + (work.Width - width) / 2, work.Y + (work.Height - height) / 2, width, height));
        SetupCommands();
        SetupReader();
        SetupDrawing();
        Root.SizeChanged += (_, _) => Responsive();
        Root.DragOver += OnDragOver;
        Root.Drop += OnDrop;
        Root.AddHandler(UIElement.KeyDownEvent, new KeyEventHandler(KeyDown), true);
        AppWindow.Closing += OnClosing;
        Closed += (_, _) =>
        {
            closed = true;
            CancelWork();
            StopSlideShow();
            noticeTimer.Stop();
            badgeTimer.Stop();
            book?.Dispose();
        };
        noticeTimer.Tick += (_, _) => { Notice.IsOpen = false; noticeTimer.Stop(); };
        badgeTimer.Tick += (_, _) => { PageBadge.Visibility = Collapsed; badgeTimer.Stop(); };
        Root.Loaded += async (_, _) =>
        {
            if (started) return;
            started = true;
            if (files is ["--self-test"])
            {
                await SelfTest();
                return;
            }
            var bitmap = new BitmapImage();
            using var logo = typeof(App).Assembly.GetManifestResourceStream("PreviewOn.png")!;
            await bitmap.SetSourceAsync(logo.AsRandomAccessStream());
            Logo.Source = bitmap;
            if (files.Length > 0) await OpenPaths(files, false);
            if (book == null) await Run(async () => Adopt([await Task.Run(Input.Sample)], false));
            DispatcherQueue.TryEnqueue(() => Reader.Focus(FocusState.Programmatic));
        };
    }

    private void Message(string text, bool error = false)
    {
        if (closed) return;
        noticeTimer.Stop();
        Notice.Message = text;
        Notice.Severity = error ? InfoBarSeverity.Warning : InfoBarSeverity.Informational;
        Notice.IsOpen = true;
        if (!error) noticeTimer.Start();
    }

    private async Task Run(Func<Task> job)
    {
        if (busy || closed) return;
        busy = true;
        Progress.Visibility = Visibility.Visible;
        Progress.IsIndeterminate = true;
        try { await job(); }
        catch (OperationCanceledException) { }
        catch (Exception e) { Message(e.Message, true); }
        finally
        {
            busy = false;
            if (!closed) { Progress.Visibility = Collapsed; Progress.IsIndeterminate = false; UpdateCommands(); }
        }
    }

    private async Task<ContentDialogResult> Ask(string title, object content, string primary, string close = "取消", string other = "")
    {
        if (inDialog || closed) return ContentDialogResult.None;
        inDialog = true;
        try
        {
            return await new ContentDialog
            {
                XamlRoot = Root.XamlRoot, Title = title, Content = content, PrimaryButtonText = primary,
                CloseButtonText = close, SecondaryButtonText = other, DefaultButton = ContentDialogButton.Primary
            }.ShowAsync();
        }
        finally { inDialog = false; }
    }

    private async Task<bool> CanReplace()
    {
        if (book?.Dirty != true) return true;
        var choice = await Ask("保留当前更改？", $"“{book.Name}”有尚未导出的修改。", "导出 PDF 副本", "取消", "放弃更改");
        if (choice == ContentDialogResult.Primary) return await SavePdf(false);
        return choice == ContentDialogResult.Secondary;
    }

    private async void OnClosing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (closing) return;
        if (busy || inDialog) { args.Cancel = true; return; }
        if (book?.Dirty != true) return;
        args.Cancel = true;
        await Run(async () => closing = await CanReplace());
        if (closing) DispatcherQueue.TryEnqueue(Close);
    }

    private void EditBook(Func<Session, int> edit, bool preserve = false)
    {
        if (!Writable || busy) return;
        try
        {
            var ids = preserve ? Selected.Select(i => book!.Sheets[i].Page.Id).ToHashSet() : null;
            var focus = edit(book!.Kernel);
            book.Refresh();
            Reload(focus, ids);
        }
        catch (Exception e) { Message(e.Message, true); }
    }

    private void Batch(Edit edit, int destination = 0)
    {
        var indices = Selected;
        EditBook(k => k.Batch(edit, indices, destination), edit is Edit.Left or Edit.Right or Edit.Move);
    }

    private void Reload(int index, HashSet<ulong>? selected = null)
    {
        CancelWork();
        ClearSelection();
        review = null;
        current = Math.Clamp(index, 0, book!.Sheets.Length - 1);
        updating = true;
        Thumbs.ItemsSource = book.Sheets.Select((s, i) => new Thumb(i, s, sideWidth)).ToArray();
        if (selected != null)
        {
            foreach (Thumb t in Thumbs.Items)
                if (selected.Contains(t.Sheet.Page.Id)) Thumbs.SelectedItems.Add(t);
        }
        else Thumbs.SelectedIndex = current;
        updating = false;
        LayoutPages();
        Navigate(current, false, false);
        RefreshSide();
        UpdateCommands();
        if (Search.Text.Trim().Length > 0) StartSearch(false);
    }

    private static bool Down(VirtualKey key) =>
        (InputKeyboardSource.GetKeyStateForCurrentThread(key) & CoreVirtualKeyStates.Down) != 0;
}
