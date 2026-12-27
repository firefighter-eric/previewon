using System.Runtime.InteropServices;
using System.Text;

namespace PreviewOn;

/// <summary>Resolve the exact foreground folder view, including the active Windows 11 tab.</summary>
internal static class ExplorerSelection
{
    internal readonly record struct View(nint Window, nint Folder, bool Desktop);

    [StructLayout(LayoutKind.Sequential)]
    private struct GuiInfo
    {
        public uint Size, Flags;
        public nint Active, Focus, Capture, MenuOwner, MoveSize, Caret;
        public int Left, Top, Right, Bottom;
    }

    [DllImport("user32.dll")] private static extern int GetGUIThreadInfo(uint thread, ref GuiInfo info);
    [DllImport("user32.dll")] private static extern nint GetParent(nint window);
    private delegate bool EnumChildProc(nint window, nint data);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(nint parent, EnumChildProc callback, nint data);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(nint window);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern nint FindWindowEx(nint parent, nint after, string className, string? title);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(nint window, StringBuilder name, int count);

    private static string Class(nint window)
    {
        var name = new StringBuilder(128);
        return GetClassName(window, name, name.Capacity) == 0 ? "" : name.ToString();
    }

    internal static View? FocusedView() => FocusedView(out _);

    internal static View? FocusedView(out bool inExplorer)
    {
        inExplorer = false;
        var info = new GuiInfo { Size = (uint)Marshal.SizeOf<GuiInfo>() };
        if (GetGUIThreadInfo(0, ref info) == 0 || info.Active == 0) return null;
        var shell = Class(info.Active);
        bool desktop = shell is "Progman" or "WorkerW";
        if (!desktop && shell is not ("CabinetWClass" or "ExploreWClass")) return null;
        inExplorer = true;
        if (info.Focus == 0 || info.Caret != 0 || info.MenuOwner != 0 ||
            info.Capture != 0 || (info.Flags & 0x1e) != 0) return null;
        // On reactivation Explorer can leave focus on its frame while the file
        // selection stays intact. Never use this fallback for a focused child.
        if (!desktop && info.Focus == info.Active) return VisibleFolder(info.Active);
        var folder = FolderFromFocus(info.Focus, info.Active, Class, GetParent);
        return folder == 0 ? null : new(info.Active, folder, desktop);
    }

    internal static nint FolderFromFocus(nint focus, nint frame, Func<nint, string> classOf, Func<nint, nint> parent)
    {
        // Windows 11 Gallery and the address/search boxes all use InputSiteWindowClass.
        // Accept XAML focus only in the folder-view island directly under the Shell view.
        var kind = classOf(focus);
        bool xaml = kind is "InputSiteWindowClass" or "Microsoft.UI.Content.DesktopChildSiteBridge"
            or "FileExplorer_FolderViewIsland";
        if (!xaml && kind is not ("DirectUIHWND" or "SysListView32")) return 0;
        var child = parent(focus);
        for (int i = 0; i < 12 && child != 0 && child != frame; i++, child = parent(child))
        {
            var ancestor = classOf(child);
            if (ancestor == "SHELLDLL_DefView")
                return !xaml || kind == "FileExplorer_FolderViewIsland" ? child : 0;
            if (xaml && ancestor is not ("Microsoft.UI.Content.DesktopChildSiteBridge" or "FileExplorer_FolderViewIsland"))
                return 0;
            kind = ancestor;
        }
        return 0;
    }

    private static View? VisibleFolder(nint frame)
    {
        // Windows 11 can keep every tab "visible" at the same coordinates.
        // Search only the topmost tab in Z order, or the frame on older shells.
        var tab = FindWindowEx(frame, 0, "ShellTabWindowClass", null);
        nint folder = 0;
        EnumChildWindows(tab != 0 ? tab : frame, (child, _) =>
        {
            if (!IsWindowVisible(child) || Class(child) != "SHELLDLL_DefView") return true;
            // During navigation wait for one unambiguous view.
            if (folder != 0) { folder = 0; return false; }
            folder = child;
            return true;
        }, 0);
        return folder == 0 ? null : new View(frame, folder, false);
    }

    private static readonly Guid ShellWindows = new("9BA05972-F6A8-11CF-A442-00A0C90A8F39");
    private static readonly Guid TopLevelBrowser = new("4C96BE40-915C-11CF-99D3-00AA004AE837");

    internal static string[] Paths(View focused, int limit)
    {
        // The shell collection can change under us while switching folders or tabs.
        // Never fall back to another tab, window, the clipboard or a parsed display name.
        object? collection = null;
        try
        {
            collection = Activator.CreateInstance(Type.GetTypeFromCLSID(ShellWindows, true)!)!;
            var windows = (IShellWindows)collection;
            int count = focused.Desktop ? 1 : windows.Count();
            for (int i = 0; i < count; ++i)
            {
                object? dispatch = null;
                IBrowser? browser = null;
                IShellView? view = null;
                try
                {
                    if (focused.Desktop)
                    {
                        object location = 0;
                        object? root = null;
                        dispatch = windows.FindWindowSW(ref location, ref root, 8, out _, 1);
                    }
                    else dispatch = windows.Item(i);
                    if (dispatch is not IServiceProvider services) continue;
                    var service = TopLevelBrowser;
                    var iid = typeof(IBrowser).GUID;
                    services.QueryService(ref service, ref iid, out browser);
                    browser.QueryActiveShellView(out view);
                    view.GetWindow(out var folder);
                    if (folder == focused.Folder) return Selected(view, limit);
                }
                catch (Exception e) when (e is COMException or InvalidCastException or InvalidComObjectException) { }
                finally { Release(view); Release(browser); Release(dispatch); }
            }
        }
        catch (Exception e) when (e is COMException or InvalidCastException or InvalidComObjectException) { }
        finally { Release(collection); }
        return [];
    }

    private static string[] Selected(IShellView view, int limit)
    {
        var result = new List<string>();
        IShellItemArray? items = null;
        try
        {
            var iid = typeof(IShellItemArray).GUID;
            view.GetItemObject(1, ref iid, out items); // SVGIO_SELECTION
            if (items == null) return [];
            items.GetCount(out var count);
            for (uint i = 0; i < Math.Min(count, 128u) && result.Count < limit; i++)
            {
                IShellItem? item = null;
                try
                {
                    items.GetItemAt(i, out item);
                    // SFGAO_FILESYSTEM, excluding folders and shortcuts.
                    item.GetAttributes(0x60010000, out var attributes);
                    if ((attributes & 0x60010000) != 0x40000000) continue;
                    item.GetDisplayName(0x80058000, out var path); // SIGDN_FILESYSPATH
                    if (FileFormats.CanPreview(path)) result.Add(path);
                }
                catch (COMException) { }
                finally { Release(item); }
            }
        }
        finally { Release(items); }
        return result.ToArray();
    }

    private static void Release(object? instance)
    {
        if (instance != null && Marshal.IsComObject(instance)) Marshal.ReleaseComObject(instance);
    }

    // Unused methods keep their COM slots in the order defined by exdisp.h and shobjidl_core.h.
    [ComImport, Guid("85CB6900-4D95-11CF-960C-0080C7F4EE85"), InterfaceType(ComInterfaceType.InterfaceIsDual)]
    private interface IShellWindows
    {
        int Count();
        [return: MarshalAs(UnmanagedType.IDispatch)] object Item([MarshalAs(UnmanagedType.Struct)] object index);
        void NewEnum(); void Register(); void RegisterPending(); void Revoke(); void OnNavigate(); void OnActivated();
        [return: MarshalAs(UnmanagedType.IDispatch)] object FindWindowSW([In, MarshalAs(UnmanagedType.Struct)] ref object location,
            [In, MarshalAs(UnmanagedType.Struct)] ref object? root, int windowClass, out int hwnd, int options);
    }

    [ComImport, Guid("6D5140C1-7436-11CE-8034-00AA006009FA"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IServiceProvider
    {
        void QueryService(ref Guid service, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IBrowser browser);
    }

    [ComImport, Guid("000214E2-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IBrowser
    {
        void GetWindow(); void ContextSensitiveHelp(); void InsertMenusSB(); void SetMenuSB(); void RemoveMenusSB();
        void SetStatusTextSB(); void EnableModelessSB(); void TranslateAcceleratorSB(); void BrowseObject();
        void GetViewStateStream(); void GetControlWindow(); void SendControlMsg();
        void QueryActiveShellView(out IShellView view);
    }

    [ComImport, Guid("000214E3-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IShellView
    {
        void GetWindow(out nint hwnd);
        void ContextSensitiveHelp(); void TranslateAccelerator(); void EnableModeless(); void UIActivate(); void Refresh();
        void CreateViewWindow(); void DestroyViewWindow(); void GetCurrentInfo(); void AddPropertySheetPages();
        void SaveViewState(); void SelectItem();
        void GetItemObject(uint which, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IShellItemArray items);
    }

    [ComImport, Guid("B63EA76D-1F85-456F-A19C-48159EFA858B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IShellItemArray
    {
        void BindToHandler(); void GetPropertyStore(); void GetPropertyDescriptionList(); void GetAttributes();
        void GetCount(out uint count);
        void GetItemAt(uint index, out IShellItem item);
    }

    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IShellItem
    {
        void BindToHandler(); void GetParent();
        void GetDisplayName(uint name, [MarshalAs(UnmanagedType.LPWStr)] out string path);
        void GetAttributes(uint mask, out uint attributes);
    }
}
