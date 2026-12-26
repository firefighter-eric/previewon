using Microsoft.UI.Xaml;

namespace PreviewOn;

public partial class App : Application
{
    internal static readonly HashSet<MainWindow> Windows = [];
    public App() => InitializeComponent();
    protected override void OnLaunched(LaunchActivatedEventArgs args) =>
        OpenWindow(Environment.GetCommandLineArgs().Skip(1).ToArray());

    internal static void OpenWindow(string[] files)
    {
        var window = new MainWindow(files);
        Windows.Add(window);
        window.Closed += (_, _) => Windows.Remove(window);
        window.Activate();
    }
}
