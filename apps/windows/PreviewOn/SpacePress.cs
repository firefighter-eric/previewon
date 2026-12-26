using System.Runtime.InteropServices;

namespace PreviewOn;

/// <summary>WM_HOTKEY has no matching key-up. Observe only the opening Space press, even
/// when it ends before the preview has acquired focus. Never wait to show the preview.</summary>
internal sealed class SpacePress : IDisposable
{
    private readonly CancellationTokenSource stop = new();
    internal Task<bool> Held { get; }
    internal static bool IsHold(int start, int end) => unchecked((uint)(end - start)) >= 300;
    internal static bool Down => GetAsyncKeyState(0x20) < 0;

    internal SpacePress() : this(GetMessageTime(), () => Down) { }
    internal SpacePress(int started, Func<bool> down) => Held = Watch(started, down, stop.Token);

    private static async Task<bool> Watch(int started, Func<bool> down, CancellationToken token)
    {
        if (!down()) return false;
        try
        {
            while (!token.IsCancellationRequested && down())
                await Task.Delay(12, token).ConfigureAwait(false);
            return !token.IsCancellationRequested && IsHold(started, Environment.TickCount);
        }
        catch (OperationCanceledException) { return false; }
    }

    public void Dispose()
    {
        stop.Cancel();
        stop.Dispose();
    }

    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] private static extern int GetMessageTime();
}
