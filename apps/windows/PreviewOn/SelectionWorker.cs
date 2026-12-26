using System.Collections.Concurrent;

namespace PreviewOn;

/// <summary>The Explorer view requires an STA. Keep slow shell calls off the editor thread.</summary>
internal sealed class SelectionWorker : IDisposable
{
    private readonly record struct Query(ExplorerSelection.View View, int Limit, TaskCompletionSource<string[]> Completion);
    private readonly BlockingCollection<Query> queue = new();

    internal SelectionWorker()
    {
        var thread = new Thread(Process) { IsBackground = true, Name = "PreviewOn Explorer selection" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
    }

    internal Task<string[]> Read(ExplorerSelection.View view, int limit)
    {
        var completion = new TaskCompletionSource<string[]>(TaskCreationOptions.RunContinuationsAsynchronously);
        queue.Add(new(view, limit, completion));
        return completion.Task;
    }

    private void Process()
    {
        foreach (var query in queue.GetConsumingEnumerable())
        {
            try { query.Completion.SetResult(ExplorerSelection.Paths(query.View, query.Limit)); }
            catch (Exception) { query.Completion.SetResult([]); }
        }
        queue.Dispose();
    }

    public void Dispose() => queue.CompleteAdding();
}
