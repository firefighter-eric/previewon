namespace PreviewOn;

public sealed partial class MainWindow
{
    // Smoke test the actual bundled process on a Windows desktop, without opening user files.
    private async Task SelfTest()
    {
        int exit = 10;
        try
        {
            Adopt([await Task.Run(Input.Sample)], false);
            await Until(() => Thumbs.Items.Count == 4 && loaded.TryGetValue(0, out var first) &&
                ((Image)first.Children[0]).Source is WriteableBitmap);
            exit = 11;
            Search.Text = "湖岸";
            await Until(() => hits.Count == 3 && current == 1 && selection.Length > 0);
            NextMatch(1);
            if (current != 2) return;
            exit = 12;
            StartMark(Tool.Highlight);
            if (Current.Marks.Length == 0 || !book!.Dirty) return;
            Search.Text = "";
            Batch(Edit.Right);
            if (Current.Page.Turns != 1) return;
            EditBook(k => k.Apply(Edit.Undo));
            if (Current.Page.Turns != 0) return;
            exit = 13;
            var snapshot = book.Sheets;
            var data = await Task.Run(() => PdfExport.Build(snapshot));
            using var check = Input.Pdf(data, "test.pdf");
            if (check.Count != 4 || check.Info(2).Annotations == 0) return;
            exit = 14;
            if (!File.Exists(Path.Combine(AppContext.BaseDirectory, "ThirdPartyNotices.zip"))) return;
            exit = 15;
            Navigate(0);
            Thumbs.SelectedItems.Add(Thumbs.Items[2]);
            if (!Selected.SequenceEqual([0, 2])) return;
            Batch(Edit.Right);
            if (!Selected.SequenceEqual([0, 2]) || book.Sheets[0].Page.Turns != 1 ||
                book.Sheets[1].Page.Turns != 0 || book.Sheets[2].Page.Turns != 1) return;
            Batch(Edit.Duplicate);
            if (book.Sheets.Length != 6 || Book.Review(book.Sheets).Length != 2) return;
            EditBook(k => k.Apply(Edit.Undo));
            if (book.Sheets.Length != 4) return;
            exit = 16;
            ToggleBookmark();
            var withBookmark = book.Sheets;
            var bookmarked = await Task.Run(() => PdfExport.Build(withBookmark));
            using var bookmarkedFile = Input.Pdf(bookmarked, "bookmarks.pdf");
            if (!bookmarkedFile.Chapters.Any(c => c.Title.StartsWith("书签"))) return;
            exit = 17;
            SetView(Reading.Single, Fit.Page);
            Navigate(3);
            await Until(() => loaded.Count == 1 && loaded.ContainsKey(3));
            SetView(Reading.Spread, Fit.Width);
            Navigate(0);
            await Until(() => loaded.ContainsKey(0) && loaded.ContainsKey(1));
            exit = 18;
            Adopt([Input.Empty()], true);
            if (book.Sheets.Length != 5 || !Current.Source.Blank) return;
            exit = 0;
        }
        catch (Exception) { /* The exit code identifies the failing phase. */ }
        finally
        {
            Environment.ExitCode = exit;
            closing = true;
            Close();
        }

        static async Task Until(Func<bool> condition)
        {
            for (int i = 0; i < 200; i++)
            {
                if (condition()) return;
                await Task.Delay(50);
            }
            throw new TimeoutException();
        }
    }
}
