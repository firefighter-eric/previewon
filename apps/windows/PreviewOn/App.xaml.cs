using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;
using System.Runtime.InteropServices;

namespace PreviewOn;

public partial class App : Application
{
    internal static readonly HashSet<MainWindow> Windows = [];
    public App() => InitializeComponent();
    protected override async void OnLaunched(LaunchActivatedEventArgs args)
    {
        var files = Environment.GetCommandLineArgs().Skip(1).ToArray();
        if (files is not ["--self-test"] && await RedirectLauncher(files.Length == 0))
        {
            Exit();
            return;
        }
        if (files is ["--tray"])
        {
            if (QuickLook.Start(trayOnly: true)) return;
            if (QuickLook.InAnotherProcess) { Exit(); return; }
            files = [];
        }
        OpenWindow(files);
        if (files is not ["--self-test"]) QuickLook.Start();
    }

    // A plain Start-menu launch should behave like clicking our tray icon.
    // Explicit file arguments keep their own window and must never be dropped.
    private static async Task<bool> RedirectLauncher(bool showEditor)
    {
        try
        {
            var instance = AppInstance.FindOrRegisterForKey("PreviewOn.Main");
            if (instance.IsCurrent)
            {
                var queue = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
                instance.Activated += (_, _) => queue.TryEnqueue(QuickLook.ActivateEditor);
            }
            else if (showEditor)
            {
                AllowSetForegroundWindow(instance.ProcessId);
                await instance.RedirectActivationToAsync(AppInstance.GetCurrent().GetActivatedEventArgs());
                return true;
            }
        }
        catch (Exception)
        {
            // If the previous instance exited mid-launch, open normally.
        }
        return false;
    }

    [DllImport("user32.dll")] private static extern bool AllowSetForegroundWindow(uint processId);

    internal static void OpenWindow(string[] files)
    {
        var window = new MainWindow(files);
        Windows.Add(window);
        window.Closed += (_, _) =>
        {
            Windows.Remove(window);
            QuickLook.Instance?.IfIdle();
        };
        window.Activate();
    }
}
