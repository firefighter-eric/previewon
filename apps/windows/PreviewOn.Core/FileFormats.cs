namespace PreviewOn.Core;

/// <summary>The file picker and Explorer preview accept exactly the same extensions.</summary>
public static class FileFormats
{
    public static IReadOnlyList<string> Extensions { get; } = Array.AsReadOnly(new[] {
        ".pdf", ".png", ".jpg", ".jpeg", ".webp", ".bmp", ".gif", ".tiff", ".tif", ".heic", ".avif"
    });

    public static bool CanPreview(string? path) => !string.IsNullOrWhiteSpace(path) &&
        Path.IsPathFullyQualified(path) && Extensions.Contains(Path.GetExtension(path), StringComparer.OrdinalIgnoreCase);
}
