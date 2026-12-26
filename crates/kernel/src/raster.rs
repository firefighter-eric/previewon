//! Portable image adjustments. Buffers are tightly packed, straight-alpha
//! sRGB RGBA8. Hosts own decoding, orientation and resampling.
use crate::{Error, layer::Style};
use std::collections::VecDeque;

pub const MAX_PIXELS: usize = 48_000_000;

pub fn rgba_len(width: usize, height: usize) -> Result<usize, Error> {
    if width == 0 || height == 0 || width > 32_768 || height > 32_768 || width * height > MAX_PIXELS
    {
        return Err(Error::Exhausted);
    }
    Ok(width * height * 4)
}

/// Returns the number of previously visible pixels made transparent.
/// Does not rotate or flip, since these are geometry transforms on the host.
pub fn adjust_rgba(
    image: &mut [u8],
    width: usize,
    height: usize,
    style: Style,
) -> Result<usize, Error> {
    style.validate()?;
    if image.len() != rgba_len(width, height)? {
        return Err(Error::InvalidSource);
    }
    let count = if style.background == 0 {
        0
    } else {
        clear_edges(image, width, height, style.background)
    };
    if [
        style.exposure,
        style.brightness,
        style.contrast,
        style.saturation,
        style.warmth,
    ]
    .iter()
    .any(|&n| n != 0.)
    {
        tone(image, style);
    }
    if style.sharpness > 0. && width > 2 && height > 2 {
        sharpen(image, width, height, style.sharpness as f32);
    }
    Ok(count)
}

fn tone(data: &mut [u8], s: Style) {
    let contrast = (1. + s.contrast) as f32;
    let slope = s.exposure.exp2() as f32 * contrast;
    let offset = (127.5 * (1. - contrast)) + s.brightness as f32 * 255.;
    let temp = s.warmth as f32 * 52.;
    let sat = s.saturation as f32;
    // Without a saturation change each output depends on just one byte.
    // Keep the scalar path for tiny images where building a table costs more.
    if sat == 0. && data.len() >= 4 * 512 {
        let mut table = [[0_u8; 256]; 3];
        for (lookup, tint) in table.iter_mut().zip([temp, 0., -temp]) {
            for (v, slot) in lookup.iter_mut().enumerate() {
                *slot = (v as f32 * slope + offset + tint + 0.5) as u8;
            }
        }
        for pixel in data.chunks_exact_mut(4) {
            if pixel[3] != 0 {
                pixel[0] = table[0][pixel[0] as usize];
                pixel[1] = table[1][pixel[1] as usize];
                pixel[2] = table[2][pixel[2] as usize];
            }
        }
        return;
    }
    for pixel in data.chunks_exact_mut(4) {
        if pixel[3] == 0 {
            continue;
        }
        let r = f32::from(pixel[0]);
        let g = f32::from(pixel[1]);
        let b = f32::from(pixel[2]);
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        let channel = |v: f32, tint: f32| ((v + (v - y) * sat) * slope + offset + tint + 0.5) as u8;
        pixel[0] = channel(r, temp);
        pixel[1] = channel(g, 0.);
        pixel[2] = channel(b, -temp);
    }
}

fn sharpen(data: &mut [u8], width: usize, height: usize, amount: f32) {
    // Two rows of scratch space suffice. Each neighbor is read before
    // modification, so scan direction cannot change the resulting image.
    let stride = width * 4;
    let mut above = data[..stride].to_vec();
    let mut row = vec![0; stride];
    for y in 1..height - 1 {
        let (done, below) = data.split_at_mut((y + 1) * stride);
        let target = &mut done[y * stride..];
        row.copy_from_slice(target);
        for x in (4..stride - 4).step_by(4) {
            if [
                row[x + 3],
                row[x - 1],
                row[x + 7],
                above[x + 3],
                below[x + 3],
            ]
            .contains(&0)
            {
                continue;
            }
            for i in x..x + 3 {
                let avg = (f32::from(row[i - 4])
                    + f32::from(row[i + 4])
                    + f32::from(above[i])
                    + f32::from(below[i]))
                    * 0.25;
                let v = f32::from(row[i]);
                target[i] = (v + (v - avg) * amount + 0.5) as u8;
            }
        }
        std::mem::swap(&mut above, &mut row);
    }
}

fn perimeter(w: usize, h: usize) -> impl Iterator<Item = usize> {
    let rows = (0..w).chain((h - 1) * w..h * w);
    rows.chain((1..h.saturating_sub(1)).flat_map(move |y| [y * w, y * w + w - 1]))
}

fn clear_edges(data: &mut [u8], w: usize, h: usize, threshold: u8) -> usize {
    // Estimate the most common border color in a 4-bit RGB histogram.
    // Compare against a fixed seed to avoid creeping through gradients.
    let mut bins = vec![[0u32; 4]; 4096];
    for n in perimeter(w, h) {
        let px = &data[n * 4..n * 4 + 4];
        if px[3] == 0 {
            continue;
        }
        let bin = (usize::from(px[0] >> 4) << 8)
            | (usize::from(px[1] >> 4) << 4)
            | usize::from(px[2] >> 4);
        for i in 0..3 {
            bins[bin][i] += u32::from(px[i]);
        }
        bins[bin][3] += 1;
    }
    let [r, g, b, total] = bins.into_iter().max_by_key(|v| v[3]).unwrap_or_default();
    if total == 0 {
        return 0;
    }
    let color = [(r / total) as u8, (g / total) as u8, (b / total) as u8];
    // Claim whole horizontal spans on discovery. Every matching pixel is
    // cleared once, and only adjacent spans need to be queued.
    let mut queue = VecDeque::<(u32, u32)>::new();
    let mut count = 0;
    let matches = |n: usize, bytes: &[u8]| {
        let i = n * 4;
        bytes[i + 3] != 0
            && bytes[i].abs_diff(color[0]) <= threshold
            && bytes[i + 1].abs_diff(color[1]) <= threshold
            && bytes[i + 2].abs_diff(color[2]) <= threshold
    };
    let mut visit = |n: usize, queue: &mut VecDeque<(u32, u32)>| {
        if !matches(n, data) {
            return n + 1;
        }
        let row = n / w * w;
        let (mut start, mut end) = (n, n + 1);
        while start > row && matches(start - 1, data) {
            start -= 1;
        }
        while end < row + w && matches(end, data) {
            end += 1;
        }
        data[start * 4..end * 4].fill(0);
        count += end - start;
        queue.push_back((start as u32, end as u32));
        end
    };
    for n in perimeter(w, h) {
        visit(n, &mut queue);
    }
    while let Some((start, end)) = queue.pop_front() {
        let (start, end) = (start as usize, end as usize);
        for mut pos in [
            start.checked_sub(w),
            (end + w <= w * h).then_some(start + w),
        ]
        .into_iter()
        .flatten()
        {
            let limit = pos + (end - start);
            while pos < limit {
                pos = visit(pos, &mut queue);
            }
        }
    }
    count
}
