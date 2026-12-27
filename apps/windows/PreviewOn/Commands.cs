using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Windowing;
using XamlStyle = Microsoft.UI.Xaml.Style;

namespace PreviewOn;

public sealed partial class MainWindow
{
    private static XamlStyle Subtle => (XamlStyle)Application.Current.Resources["SubtleButtonStyle"];
    private readonly TextBox pageNumber = new() { Width = 51, MinWidth = 38, TextAlignment = TextAlignment.Center, Padding = new(4, 5, 4, 5), FontSize = 13 };
    private readonly TextBlock pageCount = new() { VerticalAlignment = VerticalAlignment.Center, FontSize = 13, Opacity = .72, Margin = new(2,0,4,0) };
    private readonly StackPanel history = Group(), navigation = Group(), zoom = Group(), editing = Group();
    private Button undo = null!, redo = null!, percentage = null!, rotate = null!, highlight = null!, adjust = null!, markButton = null!,
        export = null!, remove = null!, duplicate = null!, add = null!, bookmark = null!, searchButton = null!, previous = null!, next = null!;

    private static StackPanel Group() => new() { Orientation = Orientation.Horizontal, Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
    private static FontIcon Icon(string glyph) => new() { Glyph = glyph, FontSize = 16 };
    private static void Divider(Panel panel) => panel.Children.Add(new Border { Width = 1, Height = 20, Margin = new(5,0,5,0),
        Background = (Brush)Application.Current.Resources["DividerStrokeColorDefaultBrush"] });

    private Button ButtonFor(Panel panel, string glyph, string name, Action? action, string? label = null)
    {
        var content = Group();
        if (glyph.Length > 0) content.Children.Add(Icon(glyph));
        if (label != null) content.Children.Add(new TextBlock { Text = label, FontSize = 13, VerticalAlignment = VerticalAlignment.Center,
            Margin = new(glyph.Length == 0 ? 0 : 5,0,0,0) });
        var button = new Button { Content = content, Style = Subtle, Height = 34, MinWidth = 34, Padding = new(8, 0, 8, 0) };
        if (action != null) button.Click += (_, _) => Invoke(action);
        AutomationProperties.SetName(button, name);
        ToolTipService.SetToolTip(button, name);
        panel.Children.Add(button);
        return button;
    }

    private void Invoke(Action action)
    {
        if (busy || inDialog) return;
        try { action(); } catch (Exception e) { Message(e.Message, true); }
    }

    private void Item(MenuFlyout menu, string text, Action action, Func<bool>? enabled = null, string? shortcut = null)
    {
        var item = new MenuFlyoutItem { Text = text, KeyboardAcceleratorTextOverride = shortcut ?? "" };
        item.Click += (_, _) => Invoke(action);
        if (enabled != null) menu.Opening += (_, _) => item.IsEnabled = enabled();
        menu.Items.Add(item);
    }
    private static void Sep(MenuFlyout menu) => menu.Items.Add(new MenuFlyoutSeparator());

    private MenuFlyout PageMenu()
    {
        var m = new MenuFlyout();
        Item(m, "在所选页后插入文件…", () => _ = Pick(true), () => Writable, "Ctrl+I");
        Item(m, "插入空白页", () => Adopt([Input.Empty()], true), () => Writable);
        Sep(m);
        Item(m, "向左旋转", () => Batch(Edit.Left), () => Writable, "Ctrl+L");
        Item(m, "向右旋转", () => Batch(Edit.Right), () => Writable, "Ctrl+R");
        Item(m, "复制所选页", () => Batch(Edit.Duplicate), () => Writable, "Ctrl+D");
        Item(m, "向前移动", () => Batch(Edit.Move, Selected.Min() - 1), () => Writable && Selected.Min() > 0);
        Item(m, "向后移动", () => Batch(Edit.Move, Selected.Min() + 1),
            () => Writable && Selected.Min() + Selected.Length < book!.Sheets.Length);
        Item(m, "删除所选页", DeletePages, () => Writable && Selected.Length < book!.Sheets.Length, "Delete");
        Sep(m);
        Item(m, "添加或移除书签", ToggleBookmark, () => Writable, "Ctrl+B");
        Item(m, "导出所选页…", () => _ = Run(() => SavePdf(true)), () => Writable);
        return m;
    }

    private void SetupCommands()
    {
        ButtonFor(Leading, "\uE700", "显示或隐藏边栏", () => ShowSide(!sideShown));
        ButtonFor(Leading, "\uE8E5", "打开文件  Ctrl+O", () => _ = Pick(false), "打开");
        Leading.Children.Add(history);
        Divider(history);
        undo = ButtonFor(history, "\uE7A7", "撤销  Ctrl+Z", () => EditBook(k => k.Apply(Edit.Undo)));
        redo = ButtonFor(history, "\uE7A6", "重做  Ctrl+Y", () => EditBook(k => k.Apply(Edit.Redo)));

        Middle.Children.Add(navigation);
        previous = ButtonFor(navigation, "\uE70E", "上一页", () => Navigate(current - 1));
        navigation.Children.Add(pageNumber);
        AutomationProperties.SetName(pageNumber, "页码");
        pageNumber.KeyDown += (_, e) =>
        {
            if (e.Key != VirtualKey.Enter) return;
            if (int.TryParse(pageNumber.Text, out var page)) Navigate(page - 1);
            Reader.Focus(FocusState.Programmatic);
            e.Handled = true;
        };
        navigation.Children.Add(pageCount);
        next = ButtonFor(navigation, "\uE70D", "下一页", () => Navigate(current + 1));
        Divider(navigation);
        Middle.Children.Add(zoom);
        ButtonFor(zoom, "\uE71F", "缩小  Ctrl+−", () => Zoom(.8));
        percentage = ButtonFor(zoom, "", "缩放与显示方式", null);
        percentage.MinWidth = 61;
        var view = new MenuFlyout();
        Item(view, "适合宽度", () => SetView(mode, Fit.Width));
        Item(view, "适合窗口", () => SetView(mode, Fit.Page), null, "Ctrl+0");
        Item(view, "实际大小", () => SetScale(1), null, "Ctrl+1");
        foreach (int n in new[] { 50, 75, 125, 150, 200, 400 })
            Item(view, n + "%", () => SetScale(n / 100d));
        Sep(view);
        Item(view, "连续滚动", () => SetView(Reading.Continuous, Fit.Width));
        Item(view, "单页", () => SetView(Reading.Single, Fit.Page));
        Item(view, "双页", () => SetView(Reading.Spread, Fit.Width));
        Item(view, "全屏", () => Fullscreen(), null, "F11");
        Item(view, "幻灯片放映", () => Fullscreen(true), null, "F5");
        percentage.Flyout = view;
        ButtonFor(zoom, "\uE8A3", "放大  Ctrl++", () => Zoom(1.25));

        Middle.Children.Add(editing);
        Divider(editing);
        rotate = ButtonFor(editing, "\uE7AD", "向右旋转  Ctrl+R", () => Batch(Edit.Right));
        highlight = ButtonFor(editing, "\uE7E6", "高亮文字或区域", () => StartMark(Tool.Highlight));
        adjust = ButtonFor(editing, "\uE9E9", "调整图片", () => _ = AdjustImage());
        markButton = ButtonFor(editing, "\uE70F", "标记工具栏  Ctrl+Shift+A", ToggleMarkup, "标记");
        searchButton = ButtonFor(Trailing, "\uE721", "搜索  Ctrl+F", FocusSearch);
        export = ButtonFor(Trailing, "\uE74E", "导出副本", null, "导出");
        export.Style = (XamlStyle)Application.Current.Resources["AccentButtonStyle"];
        export.Padding = new(12,0,12,0);
        var save = new MenuFlyout();
        Item(save, "保存 PDF 副本…", () => _ = Run(() => SavePdf(false)), () => Writable, "Ctrl+S");
        Item(save, "导出所选页…", () => _ = Run(() => SavePdf(true)), () => Writable, "Ctrl+Shift+S");
        Item(save, "导出当前页为图片…", () => _ = Run(SaveImage), () => Writable);
        Sep(save);
        Item(save, "导出前检查…", () => _ = Run(ReviewPdf), () => Writable, "Ctrl+Shift+E");
        Item(save, "打印…", () => _ = Run(Print), () => book != null && Current.Source.CanPrint, "Ctrl+P");
        export.Flyout = save;
        var more = new MenuFlyout();
        Item(more, "新建窗口", () => App.OpenWindow([]), null, "Ctrl+N");
        Item(more, "打开示例文档", () => _ = Run(async () => { if (await CanReplace()) Adopt([await Task.Run(Input.Sample)], false); }));
        Item(more, "插入文件…", () => _ = Pick(true), () => Writable, "Ctrl+I");
        Item(more, "从剪贴板插入图片", () => _ = Run(Paste), () => Writable, "Ctrl+V");
        Sep(more);
        Item(more, "显示方式与缩放", () => view.ShowAt(percentage));
        Item(more, "整理页面", () => PageMenu().ShowAt(Leading), () => Writable);
        Item(more, "标记工具栏", ToggleMarkup, () => Writable, "Ctrl+Shift+A");
        Item(more, "调整图片…", () => _ = AdjustImage(), () => Writable && !Current.Source.IsPdf && !Current.Source.Blank);
        Item(more, "提取文字 / 本机 OCR…", () => _ = Run(() => ExtractText()), () => book != null && Current.Source.CanCopy, "Ctrl+Shift+T");
        Item(more, "文档信息", () => _ = Inspect(), () => book != null, "Ctrl+J");
        Sep(more);
        Item(more, "全屏阅读", () => Fullscreen(), null, "F11");
        Item(more, "幻灯片放映", () => Fullscreen(true), null, "F5");
        Sep(more);
        var quick = new ToggleMenuFlyoutItem { Text = "资源管理器空格预览" };
        var resident = new ToggleMenuFlyoutItem { Text = "关闭窗口后保留空格预览" };
        more.Opening += (_, _) =>
        {
            bool elsewhere = QuickLook.InAnotherProcess;
            quick.Text = elsewhere ? "空格预览已在运行（请在托盘中设置）" : "资源管理器空格预览";
            quick.IsChecked = QuickLook.Instance != null || elsewhere;
            quick.IsEnabled = !elsewhere;
            resident.IsChecked = QuickLook.Instance?.StayInTray == true;
            resident.IsEnabled = QuickLook.Instance != null;
        };
        quick.Click += (_, _) =>
        {
            if (!quick.IsChecked) { QuickLook.Instance?.Disable(); return; }
            if (QuickLook.Start(explicitRequest: true)) Message("在资源管理器中选中文件，按空格预览。");
            else Message(QuickLook.InAnotherProcess ? "另一个 PreviewOn 已在提供空格预览。请使用托盘中的图标进行设置。" :
                "暂时无法启用空格预览，请检查 Windows 资源管理器。", true);
        };
        resident.Click += (_, _) =>
        {
            QuickLook.Instance?.SetResident(resident.IsChecked);
            Message(resident.IsChecked ? "关闭窗口后仍可按空格预览。右键托盘图标可以退出。" : "关闭所有窗口时退出 PreviewOn。");
        };
        more.Items.Add(quick);
        more.Items.Add(resident);
        Sep(more);
        Item(more, "关于 PreviewOn", () => _ = About());
        ButtonFor(Trailing, "\uE712", "更多操作", null).Flyout = more;
        add = ButtonFor(SideFooter, "\uE710", "插入与页面操作", null);
        add.Flyout = PageMenu();
        duplicate = ButtonFor(SideFooter, "\uE8C8", "复制所选页", () => Batch(Edit.Duplicate));
        bookmark = ButtonFor(SideFooter, "\uE8A4", "添加或移除书签", ToggleBookmark);
        remove = ButtonFor(SideFooter, "\uE74D", "删除所选页", () => Batch(Edit.Remove));
        Thumbs.ContextFlyout = PageMenu();
        var options = new MenuFlyout();
        var sensitive = new ToggleMenuFlyoutItem { Text = "区分大小写" };
        var whole = new ToggleMenuFlyoutItem { Text = "完整词语" };
        sensitive.Click += (_, _) => { matchCase = sensitive.IsChecked; StartSearch(true); };
        whole.Click += (_, _) => { wholeWord = whole.IsChecked; StartSearch(true); };
        options.Items.Add(sensitive);
        options.Items.Add(whole);
        SearchOptions.Flyout = options;
        Responsive();
        UpdateCommands();
    }

    private void Responsive()
    {
        double w = Root.ActualWidth;
        if (w <= 0) return;
        bool searchingNow = Search.FocusState != FocusState.Unfocused || Search.Text.Length > 0;
        bool box = w >= 1000 || searchingNow;
        double available = w - (box ? 120 : 0);
        history.Visibility = available >= 865 ? Visibility.Visible : Collapsed;
        navigation.Visibility = available >= 785 ? Visibility.Visible : Collapsed;
        editing.Visibility = available >= 620 ? Visibility.Visible : Collapsed;
        zoom.Visibility = available >= 448 ? Visibility.Visible : Collapsed;
        SearchArea.Visibility = box ? Visibility.Visible : Collapsed;
        SearchArea.Width = Math.Clamp(w - 860, 136, 245);
        searchButton.Visibility = SearchArea.Visibility == Collapsed ? Visibility.Visible : Collapsed;
        export.Visibility = w >= 405 || !box ? Visibility.Visible : Collapsed;
        if (w < 635 && sideShown && !searchingNow) ShowSide(false);
        if (book != null) UpdateCommands();
    }

    private void UpdateCommands()
    {
        var active = book != null;
        undo.IsEnabled = book?.State.CanUndo == 1;
        redo.IsEnabled = book?.State.CanRedo == 1;
        add.IsEnabled = duplicate.IsEnabled = bookmark.IsEnabled = markButton.IsEnabled = rotate.IsEnabled = highlight.IsEnabled = Writable;
        adjust.IsEnabled = Writable && !Current.Source.IsPdf && !Current.Source.Blank;
        remove.IsEnabled = Writable && Selected.Length < book!.Sheets.Length;
        export.IsEnabled = active;
        previous.IsEnabled = current > 0;
        next.IsEnabled = active && current + 1 < book!.Sheets.Length;
        if (book == null) return;
        DocumentTitle.Text = book.Name + (book.Dirty ? "  •  已编辑" : "") + (book.Restriction == null ? "" : "  ·  只读")
            + (navigation.Visibility == Collapsed ? $"   ·   {current + 1} / {book.Sheets.Length}" : "");
        Title = DocumentTitle.Text + " — PreviewOn";
        pageNumber.Text = (current + 1).ToString();
        pageCount.Text = "/ " + book.Sheets.Length;
        double s = current < positions.Length ? positions[current].Width / Current.Size.Width : scale;
        percentage.Content = $"{s * 100:0}%";
        bookmark.Opacity = Current.Style.Bookmarked != 0 ? 1 : .65;
    }

    private void ToggleBookmark() => EditBook(k => k.SetStyle(current, Current.Style with { Bookmarked = (byte)(1 - Current.Style.Bookmarked) }));
    private void DeletePages()
    {
        if (chosen >= 0) DeleteMark(); else Batch(Edit.Remove);
    }

    private void FocusSearch()
    {
        SearchArea.Visibility = Visibility.Visible;
        Search.Focus(FocusState.Programmatic);
        Search.SelectAll();
        Responsive();
    }

    private void KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (inDialog || busy || book == null) return;
        bool ctrl = Down(VirtualKey.Control), shift = Down(VirtualKey.Shift);
        if (e.OriginalSource is TextBox or PasswordBox || FocusManager.GetFocusedElement(Root.XamlRoot) is TextBox)
        {
            if (ctrl && e.Key == VirtualKey.F) FocusSearch();
            return;
        }
        Action? action = ctrl ? e.Key switch
        {
            VirtualKey.O => () => _ = Pick(false), VirtualKey.I => () => _ = Pick(true),
            VirtualKey.N => () => App.OpenWindow([]), VirtualKey.F => FocusSearch,
            VirtualKey.S => () => _ = Run(() => SavePdf(shift)),
            VirtualKey.P => () => _ = Run(Print), VirtualKey.B => ToggleBookmark,
            VirtualKey.J => () => _ = Inspect(), VirtualKey.D => () => Batch(Edit.Duplicate),
            VirtualKey.A when shift => ToggleMarkup, VirtualKey.A => () => Thumbs.SelectAll(),
            VirtualKey.T when shift => () => _ = Run(() => ExtractText()),
            VirtualKey.E when shift => () => _ = Run(ReviewPdf),
            VirtualKey.C => () => CopyText(selectedText), VirtualKey.V => () => _ = Run(Paste),
            VirtualKey.R => () => Batch(Edit.Right), VirtualKey.L => () => Batch(Edit.Left),
            VirtualKey.Z => () => EditBook(k => k.Apply(shift ? Edit.Redo : Edit.Undo)),
            VirtualKey.Y => () => EditBook(k => k.Apply(Edit.Redo)),
            VirtualKey.Number0 => () => SetView(mode, Fit.Page),
            VirtualKey.Number1 => () => SetScale(1),
            VirtualKey.Add or (VirtualKey)187 => () => Zoom(1.25),
            VirtualKey.Subtract or (VirtualKey)189 => () => Zoom(.8), _ => null
        } : e.Key switch
        {
            VirtualKey.Escape => () =>
            {
                if (AppWindow.Presenter.Kind == AppWindowPresenterKind.FullScreen) Fullscreen();
                else { ClearSelection(); SetTool(Tool.Select); }
            },
            VirtualKey.F11 => () => Fullscreen(), VirtualKey.F5 => () => Fullscreen(true),
            VirtualKey.F3 => () => NextMatch(shift ? -1 : 1),
            VirtualKey.Home => () => Navigate(0), VirtualKey.End => () => Navigate(book.Sheets.Length - 1),
            VirtualKey.Left when Down(VirtualKey.Menu) => () => History(true),
            VirtualKey.Right when Down(VirtualKey.Menu) => () => History(false),
            VirtualKey.Left or VirtualKey.PageUp => () => Navigate(current - 1),
            VirtualKey.Right or VirtualKey.PageDown => () => Navigate(current + 1),
            VirtualKey.Delete => DeletePages, _ => null
        };
        if (action != null) { e.Handled = true; Invoke(action); }
    }
}
