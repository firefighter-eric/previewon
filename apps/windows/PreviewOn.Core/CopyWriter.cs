using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace PreviewOn.Core;

public static partial class CopyWriter
{
    [StructLayout(LayoutKind.Sequential)]
    private struct FileInfo
    {
        internal uint Attributes, CreatedLow, CreatedHigh, AccessLow, AccessHigh, WriteLow, WriteHigh,
            Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
    }

    [LibraryImport("kernel32.dll", SetLastError = true)]
    private static partial int GetFileInformationByHandle(SafeFileHandle file, out FileInfo info);

    private static (uint, uint, uint) Identity(string path)
    {
        using var file = File.OpenHandle(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        if (GetFileInformationByHandle(file, out var data) == 0) throw new IOException("无法核对文件身份。");
        return (data.Volume, data.IndexHigh, data.IndexLow);
    }

    public static void Validate(string destination, IEnumerable<string> paths)
    {
        var path = Path.GetFullPath(destination);
        if (path.AsSpan(Path.GetPathRoot(path)!.Length).Contains(':')) throw new IOException("请使用普通文件路径。");
        var exists = File.Exists(path);
        var identity = exists ? Identity(path) : default;
        foreach (var original in paths)
        {
            if (StringComparer.OrdinalIgnoreCase.Equals(Path.GetFullPath(original), path) ||
                (exists && File.Exists(original) && Identity(original) == identity))
                throw new IOException("此位置是已打开的原件。请为副本另选文件名。");
        }
    }

    public static void Save(string destination, byte[] data, string[] originals)
    {
        Validate(destination, originals);
        var path = Path.GetFullPath(destination);
        var temp = Path.Combine(Path.GetDirectoryName(path)!, $".previewon-{Guid.NewGuid():N}.tmp");
        using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
        {
            try { stream.Write(data); stream.Flush(true); }
            catch { stream.Dispose(); File.Delete(temp); throw; }
        }
        try
        {
            Validate(destination, originals);
            File.Move(temp, path, true);
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
    }
}
