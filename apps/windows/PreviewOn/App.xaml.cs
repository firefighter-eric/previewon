using Microsoft.UI.Xaml;

namespace PreviewOn;

public partial class App : Application
{
    internal static readonly HashSet<MainWindow> Windows = [];
    public App() => InitializeComponent();
    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        var files = Environment.GetCommandLineArgs().Skip(1).ToArray();
        if (files is ["--tray"])
        {
            if (QuickLook.Start(trayOnly: true)) return;
            if (QuickLook.InAnotherProcess) { Exit(); return; }
            files = [];
        }
        OpenWindow(files);
        if (files is not ["--self-test"]) QuickLook.Start();
    }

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
