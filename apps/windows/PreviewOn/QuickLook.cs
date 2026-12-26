using System.Runtime.InteropServices;
using WinRT.Interop;

namespace PreviewOn;

/// <summary>One tray owner per interactive session. No keyboard hook or startup entry.</summary>
internal sealed class QuickLook : IDisposable
{
    private const uint WM_HOTKEY = 0x0312, TrayMessage = 0x8000 + 52;
    private const int SpaceId = 0x4932;
    private const string Owner = @"Local\PreviewOn.QuickLook";
    private static readonly string Preference = Path.Combine(Environment.GetFolderPath(
        Environment.SpecialFolder.LocalApplicationData), "PreviewOn", "space-preview.txt");
    private readonly Mutex owner;
    private readonly Window host = new();
    private readonly nint hwnd;
    private readonly SubclassProc procedure;
    private readonly WinEventProc changed;
    private readonly uint taskbarCreated = RegisterWindowMessage("TaskbarCreated");
    private readonly DispatcherTimer settle = new() { Interval = TimeSpan.FromMilliseconds(35) };
    private readonly System.Drawing.Icon icon = new(Path.Combine(AppContext.BaseDirectory, "PreviewOn.ico"), 32, 32);
    private nint foregroundHook, focusHook;
    private bool registered, disposed, checking, recheck, tray, opening;
    private SelectionWorker? worker;
    private ExplorerSelection.View? armed;
    private PreviewWindow? popup;

    internal static QuickLook? Instance { get; private set; }
    internal bool StayInTray { get; private set; }
    internal static bool InAnotherProcess { get; private set; }

    internal static bool Start(bool trayOnly = false, bool explicitRequest = false)
    {
        if (Instance != null) return true;
        string mode = "";
        try { if (File.Exists(Preference)) mode = File.ReadAllText(Preference); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        if (mode == "off" && !trayOnly && !explicitRequest) return false;

        Mutex? mutex = null;
        QuickLook? service = null;
        try
        {
            mutex = new Mutex(false, Owner, out var created);
            InAnotherProcess = !created;
            if (!created) { mutex.Dispose(); return false; }
            service = new QuickLook(mutex) { StayInTray = trayOnly || mode == "tray" };
            if (!service.Attach()) { service.Dispose(); return false; }
            Instance = service;
            if (explicitRequest) service.Remember();
            return true;
        }
        catch
        {
            if (service != null) service.Dispose(); else mutex?.Dispose();
            // The normal editor must remain usable if the Windows shell is unavailable.
            return false;
        }
    }

    private QuickLook(Mutex mutex)
    {
        owner = mutex;
        hwnd = WindowNative.GetWindowHandle(host);
        procedure = Message;
        changed = OnWinEvent;
        settle.Tick += Check;
    }

    private bool Attach()
    {
        if (!SetWindowSubclass(hwnd, procedure, 1, 0)) return false;
        foregroundHook = SetWinEventHook(3, 9, 0, changed, 0, 0, 0); // foreground, menu and pointer capture changes
        focusHook = SetWinEventHook(0x8005, 0x8009, 0, changed, 0, 0, 0); // focus and selection only
        if (foregroundHook == 0 || focusHook == 0 || !Notify(0)) return false;
        tray = true;
        worker = new SelectionWorker();
        Refresh();
        return true;
    }

    internal void SetResident(bool enabled)
    {
        StayInTray = enabled;
        Remember();
        IfIdle();
    }

    internal void Disable()
    {
        Remember("off");
        Dispose();
    }

    private void Remember(string? value = null)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(Preference)!);
            File.WriteAllText(Preference, value ?? (StayInTray ? "tray" : "window"));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    internal void IfIdle()
    {
        if (!StayInTray && App.Windows.Count == 0 && popup == null) Dispose();
    }

    private void OnWinEvent(nint hook, uint kind, nint source, int id, int child, uint thread, uint time)
    {
        if (disposed) return;
        try { Refresh(); }
        catch { Disarm(); }
    }

    private void Refresh()
    {
        if (disposed || opening || popup != null) { Disarm(); return; }
        var focus = ExplorerSelection.FocusedView();
        if (focus != armed || focus == null) Disarm();
        if (focus == null) { settle.Stop(); return; }
        if (!settle.IsEnabled) settle.Start();
    }

    private async void Check(object? sender, object e)
    {
        settle.Stop();
        if (disposed || opening || popup != null) return;
        if (checking) { recheck = true; return; }
        checking = true;
        try
        {
            if (ExplorerSelection.FocusedView() is not { } view) { Disarm(); return; }
            bool selected = (await worker!.Read(view, 1)).Length != 0;
            if (disposed || opening || popup != null) return;
            if (!selected || view != ExplorerSelection.FocusedView()) { Disarm(); return; }
            if (!registered && SpacePress.Down) { settle.Start(); return; }
            // Reserve unmodified Space only while a supported file has focus.
            if (!registered && RegisterHotKey(hwnd, SpaceId, 0x4000, 0x20)) // MOD_NOREPEAT
            {
                armed = view;
                registered = true;
            }
        }
        catch { Disarm(); }
        finally
        {
            checking = false;
            if (recheck && !disposed) { recheck = false; Refresh(); }
        }
    }

    private void Disarm()
    {
        if (registered) UnregisterHotKey(hwnd, SpaceId);
        registered = false;
        armed = null;
    }

    private async void ShowPreview(SpacePress press)
    {
        bool attached = false;
        try
        {
            if (disposed || opening || !registered || armed is not { } view || view != ExplorerSelection.FocusedView()) return;
            opening = true;
            Disarm();
            var paths = await worker!.Read(view, 128);
            if (disposed || paths.Length == 0 || view != ExplorerSelection.FocusedView() ||
                (press.Held.IsCompletedSuccessfully && press.Held.Result)) return;
            var window = new PreviewWindow(paths, view.Window);
            popup = window;
            window.Closed += (_, _) =>
            {
                press.Dispose();
                if (popup == window) popup = null;
                if (!disposed) { Refresh(); IfIdle(); }
            };
            attached = true;
            window.Show(press.Held);
        }
        catch { if (attached) popup?.Close(); }
        finally
        {
            if (!attached) press.Dispose();
            opening = false;
            if (!disposed && popup == null) Refresh();
        }
    }

    private nint Message(nint window, uint message, nuint w, nint l, nuint id, nuint data)
    {
        try
        {
            if (message == WM_HOTKEY && w == SpaceId)
            {
                var press = new SpacePress();
                if (!host.DispatcherQueue.TryEnqueue(() => ShowPreview(press))) press.Dispose();
                return 0;
            }
            if (message == TrayMessage)
            {
                if (l == 0x202) host.DispatcherQueue.TryEnqueue(ShowEditor); // WM_LBUTTONUP
                if (l == 0x205) host.DispatcherQueue.TryEnqueue(Menu); // WM_RBUTTONUP
                return 0;
            }
            if (message == taskbarCreated && !disposed)
            {
                tray = Notify(0);
                if (!tray) host.DispatcherQueue.TryEnqueue(Dispose);
            }
        }
        catch { Disarm(); }
        return DefSubclassProc(window, message, w, l);
    }

    private void ShowEditor()
    {
        if (disposed) return;
        if (App.Windows.LastOrDefault() is not { } editor) App.OpenWindow([]);
        else
        {
            var handle = WindowNative.GetWindowHandle(editor);
            if (IsIconic(handle)) ShowWindow(handle, 9);
            editor.Activate();
            SetForegroundWindow(handle);
        }
    }

    private void Menu()
    {
        if (disposed || !GetCursorPos(out var pt)) return;
        var menu = CreatePopupMenu();
        if (menu == 0) return;
        uint choice;
        try
        {
            AppendMenu(menu, 0, 1, "打开 PreviewOn");
            AppendMenu(menu, StayInTray ? 8u : 0u, 2, "关闭窗口后保留空格预览");
            AppendMenu(menu, 0x800, 0, null);
            AppendMenu(menu, 0, 3, "退出快速预览");
            SetForegroundWindow(hwnd);
            choice = TrackPopupMenu(menu, 0x102, pt.X, pt.Y, 0, hwnd, 0);
            PostMessage(hwnd, 0, 0, 0);
        }
        finally { DestroyMenu(menu); }
        if (choice == 1) ShowEditor();
        if (choice == 2) SetResident(!StayInTray);
        if (choice == 3) Dispose();
    }

    private bool Notify(uint action)
    {
        var info = new NotifyIcon
        {
            Size = (uint)Marshal.SizeOf<NotifyIcon>(), Window = hwnd, Id = 1, Flags = 7,
            Message = TrayMessage, Icon = icon.Handle, Tip = "PreviewOn  ·  选中文件后按空格预览"
        };
        return Shell_NotifyIcon(action, ref info);
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        if (Instance == this) Instance = null;
        Disarm();
        settle.Stop();
        settle.Tick -= Check;
        if (foregroundHook != 0) UnhookWinEvent(foregroundHook);
        if (focusHook != 0) UnhookWinEvent(focusHook);
        worker?.Dispose();
        if (tray) Notify(2);
        RemoveWindowSubclass(hwnd, procedure, 1);
        icon.Dispose();
        owner.Dispose();
        popup?.Close();
        host.Close();
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct NotifyIcon
    {
        public uint Size;
        public nint Window;
        public uint Id, Flags, Message;
        public nint Icon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Tip;
        public uint State, StateMask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string? Info;
        public uint Timeout;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string? Title;
        public uint InfoFlags;
        public Guid Guid;
        public nint BalloonIcon;
    }
    [StructLayout(LayoutKind.Sequential)] private struct Point { public int X, Y; }
    private delegate nint SubclassProc(nint window, uint message, nuint w, nint l, nuint id, nuint data);
    private delegate void WinEventProc(nint hook, uint kind, nint source, int id, int child, uint thread, uint time);
    [DllImport("comctl32.dll")] private static extern bool SetWindowSubclass(nint window, SubclassProc callback, nuint id, nuint data);
    [DllImport("comctl32.dll")] private static extern bool RemoveWindowSubclass(nint window, SubclassProc callback, nuint id);
    [DllImport("comctl32.dll")] private static extern nint DefSubclassProc(nint window, uint message, nuint w, nint l);
    [DllImport("user32.dll")] private static extern nint SetWinEventHook(uint low, uint high, nint dll, WinEventProc callback, uint process, uint thread, uint flags);
    [DllImport("user32.dll")] private static extern bool UnhookWinEvent(nint hook);
    [DllImport("user32.dll")] private static extern bool RegisterHotKey(nint window, int id, uint modifiers, uint key);
    [DllImport("user32.dll")] private static extern bool UnregisterHotKey(nint window, int id);
    [DllImport("user32.dll")] internal static extern bool SetForegroundWindow(nint window);
    [DllImport("user32.dll")] private static extern bool IsIconic(nint window);
    [DllImport("user32.dll")] private static extern bool ShowWindow(nint window, int command);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern uint RegisterWindowMessage(string name);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] private static extern bool Shell_NotifyIcon(uint action, ref NotifyIcon data);
    [DllImport("user32.dll")] private static extern nint CreatePopupMenu();
    [DllImport("user32.dll")] private static extern bool DestroyMenu(nint menu);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool AppendMenu(nint menu, uint flags, nuint id, string? text);
    [DllImport("user32.dll")] private static extern bool GetCursorPos(out Point point);
    [DllImport("user32.dll")] private static extern uint TrackPopupMenu(nint menu, uint flags, int x, int y, int reserved, nint owner, nint rect);
    [DllImport("user32.dll")] private static extern bool PostMessage(nint window, uint message, nuint w, nint l);
}
