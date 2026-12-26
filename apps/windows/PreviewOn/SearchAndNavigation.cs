using Windows.ApplicationModel.DataTransfer;

namespace PreviewOn;

public sealed record NavigationRow(string Label, string Text, Action Open)
{
    public override string ToString() => $"{Label} {Text}";
}

public sealed partial class MainWindow
{
    private readonly List<(int Index, TextHit Hit)> hits = [];
    private CancellationTokenSource? searchToken;
    private int foundIndex = -1;
    private bool matchCase, wholeWord, searching;

    private async void StartSearch(bool openResults)
    {
        searchToken?.Cancel();
        searchToken?.Dispose();
        searchToken = new();
        var token = searchToken.Token;
        var query = Search.Text.Trim();
        hits.Clear();
        foundIndex = -1;
        searching = false;
        if (book == null) return;
        if (openResults) ClearSelection();
        if (query.Length == 0)
        {
            if (SideMode.SelectedIndex == 4) SideMode.SelectedIndex = 0;
            return;
        }
        if (openResults) { ShowSide(true); SideMode.SelectedIndex = 4; }
        searching = true;
        RefreshSide();
        var pages = book.Sheets;
        bool sensitive = matchCase, whole = wholeWord;
        try
        {
            await Task.Delay(180, token);
            var found = await Task.Run(() =>
            {
                var all = new List<(int, TextHit)>();
                for (int i = 0; i < pages.Length && all.Count < 5000; ++i)
                {
                    token.ThrowIfCancellationRequested();
                    foreach (var hit in TextLayer.Read(pages[i]).Find(query, sensitive, whole))
                    {
                        all.Add((i, hit));
                        if (all.Count == 5000) break;
                    }
                }
                return all;
            }, token);
            if (token.IsCancellationRequested || closed) return;
            hits.AddRange(found);
            searching = false;
            RefreshSide();
            if (openResults && hits.Count != 0) NextMatch(1);
        }
        catch (OperationCanceledException) { }
        catch (Exception e) { if (!token.IsCancellationRequested) { searching = false; Message(e.Message, true); RefreshSide(); } }
    }

    private void NextMatch(int step)
    {
        if (hits.Count == 0) return;
        foundIndex = (foundIndex + step + hits.Count) % hits.Count;
        var hit = hits[foundIndex];
        Navigate(hit.Index);
        ShowText(hit.Hit with { Text = Search.Text.Trim() });
        if (SideMode.SelectedIndex == 4 && foundIndex < Results.Items.Count)
            Results.ScrollIntoView(Results.Items[foundIndex]);
        BadgeText.Text = $"第 {current + 1} 页    ·    {foundIndex + 1} / {hits.Count} 个匹配";
    }

    private void ShowText(TextHit hit)
    {
        selectedText = hit.Text;
        selection = hit.Boxes;
        if (selection.Length > 0)
        {
            var box = Current.View(selection[0]);
            var r = positions[current];
            var y = Math.Max(0, box.Y - .3 * Reader.ActualHeight / r.Height);
            Jump(y, Math.Max(0, r.X + box.X * r.Width - Reader.ActualWidth * .3));
        }
        PaintSelection(current);
    }

    private void RefreshSide()
    {
        if (book == null) return;
        var category = SideMode.SelectedIndex;
        Thumbs.Visibility = category == 0 ? Visibility.Visible : Collapsed;
        Results.Visibility = category != 0 ? Visibility.Visible : Collapsed;
        EmptyList.Text = "";
        Results.ItemsSource = null;
        if (category == 0) return;
        var entries = new List<NavigationRow>();
        void Row(int at, string text, Action click)
        {
            entries.Add(new NavigationRow($"第 {at + 1} 页", text, click));
        }
        if (category == 4)
        {
            for (int n = 0; n < hits.Count; n++)
            {
                int index = n;
                var entry = hits[n];
                Row(entry.Index, book.Sheets[entry.Index].Source.CanCopy ? entry.Hit.Text : "匹配文字",
                    () => { foundIndex = index; NextMatch(0); });
            }
        }
        else
        {
            var chapters = category == 1 ? book.Sheets.Select(s => s.Source).Distinct()
                .ToDictionary(s => s, s => s.Chapters.ToLookup(c => c.Offset)) : null;
            for (int i = 0; i < book.Sheets.Length; i++)
            {
                var s = book.Sheets[i];
                int page = i;
                if (category == 1)
                    foreach (var chapter in chapters![s.Source][(int)s.Page.Offset])
                        Row(i, new string(' ', chapter.Depth * 2) + chapter.Title, () => Navigate(page));
                if (category == 2 && s.Style.Bookmarked != 0) Row(i, s.Source.Name, () => Navigate(page));
                if (category != 3) continue;
                for (int j = 0; j < s.Marks.Length; ++j)
                {
                    var m = s.Marks[j];
                    if ((m.Traits & Mark.Continuation) != 0) continue;
                    int index = j;
                    Row(i, m.Text.Length > 0 ? m.Text : KindName(m.Kind), () =>
                    {
                        Navigate(page);
                        MarkupBar.Visibility = Visibility.Visible;
                        SetTool(Tool.Move);
                        ChooseMark(index);
                    });
                }
            }
        }
        Results.ItemsSource = entries;
        if (entries.Count == 0)
            EmptyList.Text = category switch
            {
                1 => "此文档没有目录", 2 => "还没有书签", 3 => "还没有新增标记",
                _ => searching ? "正在搜索…" : Search.Text.Length == 0 ? "输入文字开始搜索" : "没有匹配的文字"
            };
    }

    private void CopyText(string value)
    {
        if (!Current.Source.CanCopy) { Message("文档限制复制。", true); return; }
        if (string.IsNullOrWhiteSpace(value)) return;
        var data = new DataPackage();
        data.SetText(value);
        Clipboard.SetContent(data);
        Message("已复制文字");
    }

    private async Task ExtractText(bool forceOcr = false)
    {
        var sheet = Current;
        if (!sheet.Source.CanCopy) { Message("文档限制复制。", true); return; }
        var layer = await Task.Run(() => TextLayer.Read(sheet));
        if (layer.Text.Length == 0 || forceOcr)
            layer = await Task.Run(() => TextLayer.Recognize(sheet));
        if (layer.Text.Length == 0) { Message("当前页没有识别到文字。"); return; }
        var text = new TextBox { Text = layer.Text, IsReadOnly = true, AcceptsReturn = true,
            TextWrapping = TextWrapping.Wrap, Width = 410, Height = 310 };
        var result = await Ask(layer.Recognized ? "本机 OCR 识别结果" : "当前页文字", text, "复制文字", "关闭", layer.Recognized ? "" : "使用 OCR");
        if (result == ContentDialogResult.Primary) CopyText(text.SelectedText.Length > 0 ? text.SelectedText : text.Text);
        if (result == ContentDialogResult.Secondary) await ExtractText(true);
    }
}
