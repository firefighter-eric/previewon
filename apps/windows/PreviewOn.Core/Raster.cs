using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using PreviewOn.Kernel;
using Windows.Storage.Streams;
using Windows.Graphics.Imaging;
using static PreviewOn.Core.PdfNative;
using ImageEncoder = System.Drawing.Imaging.Encoder;

namespace PreviewOn.Core;

public readonly record struct Pixels(byte[] Bytes, int Width, int Height);

public static class Raster
{
    public const int MaxPixels = 48_000_000;
    internal static async Task<Pixels> Decode(byte[] data)
    {
        using var stream = new InMemoryRandomAccessStream();
        using (var writer = new DataWriter(stream))
        {
            writer.WriteBytes(data);
            await writer.StoreAsync();
            writer.DetachStream();
        }
        stream.Seek(0);
        var decoder = await BitmapDecoder.CreateAsync(stream);
        var w = (int)decoder.OrientedPixelWidth;
        var h = (int)decoder.OrientedPixelHeight;
        Validate(w, h);
        var pixels = await decoder.GetPixelDataAsync(BitmapPixelFormat.Rgba8, BitmapAlphaMode.Straight,
            new BitmapTransform(), ExifOrientationMode.RespectExifOrientation, ColorManagementMode.ColorManageToSRgb);
        return new(pixels.DetachPixelData(), w, h);
    }

    // Decode to the premultiplied BGRA used by WriteableBitmap. Never feed a
    // downsampled preview into an editable Input or copy the full image to GDI+.
    internal static async Task<Pixels> DecodePreview(Stream file, int longEdge, CancellationToken token)
    {
        using var stream = file.AsRandomAccessStream();
        var decoder = await BitmapDecoder.CreateAsync(stream).AsTask(token).ConfigureAwait(false);
        uint width = decoder.PixelWidth, height = decoder.PixelHeight;
        if (width == 0 || height == 0) throw new InvalidDataException("图片尺寸无效。");
        double scale = Math.Min(1d, Math.Clamp(longEdge, 1, 3000) / (double)Math.Max(width, height));
        int w = Math.Max(1, (int)Math.Round(width * scale));
        int h = Math.Max(1, (int)Math.Round(height * scale));
        var transform = new BitmapTransform
        {
            ScaledWidth = (uint)w, ScaledHeight = (uint)h,
            InterpolationMode = BitmapInterpolationMode.Fant
        };
        var pixels = await decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied,
            transform, ExifOrientationMode.RespectExifOrientation, ColorManagementMode.ColorManageToSRgb)
            .AsTask(token).ConfigureAwait(false);
        token.ThrowIfCancellationRequested();
        // The decoder scales before applying EXIF orientation.
        if (decoder.OrientedPixelWidth != width) (w, h) = (h, w);
        var bytes = pixels.DetachPixelData();
        if (bytes.Length != w * h * 4) throw new InvalidDataException("预览图像尺寸不匹配。");
        return new(bytes, w, h);
    }

    private static void Validate(int w, int h)
    {
        if (w <= 0 || h <= 0 || w > 32767 || h > 32767 || (long)w * h > MaxPixels)
            throw new InvalidDataException("图像尺寸过大。请将长边设在 32767 像素以内，总像素不超过 4800 万。");
    }

    public static Size Dimensions(SizeF size, int longEdge)
    {
        var ratio = longEdge / Math.Max(size.Width, size.Height);
        var w = Math.Max(1, (int)Math.Round(size.Width * ratio));
        var h = Math.Max(1, (int)Math.Round(size.Height * ratio));
        Validate(w, h);
        return new(w, h);
    }

    internal static Bitmap ImageSource(Sheet sheet)
    {
        var size = sheet.Source.Sizes[0];
        int w = (int)size.Width, h = (int)size.Height;
        var rgba = (byte[])sheet.Source.Pixels!.Clone();
        var style = sheet.Style;
        if (style != default) Session.Adjust(rgba, w, h, style);
        for (int i = 0; i < rgba.Length; i += 4)
            (rgba[i], rgba[i + 2]) = (rgba[i + 2], rgba[i]);
        var image = new Bitmap(w, h, PixelFormat.Format32bppArgb);
        var bits = image.LockBits(new(0, 0, w, h), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
        try { Marshal.Copy(rgba, 0, bits.Scan0, rgba.Length); }
        finally { image.UnlockBits(bits); }
        if (style.FlipX != 0) image.RotateFlip(RotateFlipType.RotateNoneFlipX);
        if (style.FlipY != 0) image.RotateFlip(RotateFlipType.RotateNoneFlipY);
        return image;
    }

    public static Bitmap Render(Sheet sheet, int longEdge, bool white = false)
    {
        var size = Dimensions(sheet.Size, longEdge);
        int w = size.Width, h = size.Height;
        var output = new Bitmap(w, h, PixelFormat.Format32bppArgb);
        try
        {
            using (var background = Graphics.FromImage(output))
                background.Clear(white || sheet.Source.Pixels == null ? Color.White : Color.Transparent);
            if (sheet.Source.IsPdf)
            {
                var crop = sheet.RotatedCrop;
                var fullW = checked((int)Math.Round(w / crop.Width));
                var fullH = checked((int)Math.Round(h / crop.Height));
                var left = -(int)Math.Round(fullW * crop.X);
                var top = -(int)Math.Round(fullH * (1 - crop.Top));
                sheet.Source.WithPage((int)sheet.Page.Offset, page =>
                {
                    WithBitmap(output, ImageLockMode.ReadWrite, b =>
                        FPDF_RenderPageBitmap(b, page, left, top, fullW, fullH, (int)sheet.Page.Turns, 1));
                    return true;
                });
            }
            else if (!sheet.Source.Blank)
            {
                using var image = ImageSource(sheet);
                image.RotateFlip((RotateFlipType)sheet.Page.Turns);
                var crop = sheet.RotatedCrop;
                using var g = Graphics.FromImage(output);
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.Half;
                using var attributes = new ImageAttributes();
                attributes.SetWrapMode(WrapMode.TileFlipXY);
                g.DrawImage(image, new Rectangle(0, 0, w, h),
                    (float)(crop.X * image.Width), (float)((1 - crop.Top) * image.Height),
                    (float)(crop.Width * image.Width), (float)(crop.Height * image.Height),
                    GraphicsUnit.Pixel, attributes);
            }
            if (sheet.Marks.Length > 0)
            {
                using var g = Graphics.FromImage(output);
                Artwork.Draw(g, sheet, w, h);
            }
            return output;
        }
        catch { output.Dispose(); throw; }
    }

    internal static void WithBitmap(Bitmap image, ImageLockMode mode, Action<nint> use)
    {
        var bits = image.LockBits(new(0, 0, image.Width, image.Height), mode, PixelFormat.Format32bppArgb);
        try
        {
            var b = Require(FPDFBitmap_CreateEx(image.Width, image.Height, 4, bits.Scan0, bits.Stride));
            try { use(b); }
            finally { FPDFBitmap_Destroy(b); }
        }
        finally { image.UnlockBits(bits); }
    }

    public static Pixels Display(Sheet sheet, int edge)
    {
        using var image = Render(sheet, edge);
        var bytes = new byte[image.Width * image.Height * 4];
        var bits = image.LockBits(new(0, 0, image.Width, image.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppPArgb);
        try { Marshal.Copy(bits.Scan0, bytes, 0, bytes.Length); }
        finally { image.UnlockBits(bits); }
        return new(bytes, image.Width, image.Height);
    }

    public static byte[] Encode(Sheet sheet, int edge, bool jpeg, int quality = 90)
    {
        using var bitmap = Render(sheet, edge, jpeg);
        using var stream = new MemoryStream();
        if (jpeg)
        {
            using var options = new EncoderParameters(1);
            options.Param[0] = new EncoderParameter(ImageEncoder.Quality, (long)Math.Clamp(quality, 1, 100));
            bitmap.Save(stream, ImageCodecInfo.GetImageEncoders().First(c => c.FormatID == ImageFormat.Jpeg.Guid), options);
        }
        else bitmap.Save(stream, ImageFormat.Png);
        stream.Position = 0;
        using var verify = Image.FromStream(stream);
        if (verify.Size != bitmap.Size) throw new InvalidDataException("图片尺寸回读不一致。");
        return stream.ToArray();
    }
}
