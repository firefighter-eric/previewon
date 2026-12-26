use previewon_kernel::{
    layer::Style,
    raster::{adjust_rgba, rgba_len},
};

#[test]
fn identity_invalid_and_single_pixel() {
    let mut image = [16, 64, 128, 111];
    let neutral = Style::default();
    assert_eq!(adjust_rgba(&mut image, 1, 1, neutral), Ok(0));
    assert_eq!(image, [16, 64, 128, 111]);
    assert!(rgba_len(32768, 32768).is_err());
    assert!(rgba_len(0, 42).is_err());
    assert!(rgba_len(usize::MAX, usize::MAX).is_err());
    assert!(adjust_rgba(&mut image, 1, 2, neutral).is_err());
    assert!(
        adjust_rgba(
            &mut image,
            1,
            1,
            Style {
                background: 151,
                ..neutral
            }
        )
        .is_err()
    );
    assert_eq!(
        adjust_rgba(
            &mut image,
            1,
            1,
            Style {
                exposure: 1.,
                ..neutral
            }
        ),
        Ok(0)
    );
    assert_eq!(image, [32, 128, 255, 111]);
    adjust_rgba(
        &mut image,
        1,
        1,
        Style {
            saturation: -1.,
            ..neutral
        },
    )
    .unwrap();
    assert_eq!(image[0], image[1]);
    assert_eq!(image[2], image[1]);
    assert_eq!(image[3], 111);
}

#[test]
fn connected_background_preserves_an_enclosed_matching_region() {
    let mut image = vec![255; 7 * 7 * 4];
    for y in 1..6 {
        for x in 1..6 {
            if x == 1 || x == 5 || y == 1 || y == 5 {
                let i = (y * 7 + x) * 4;
                image[i..i + 3].fill(12);
            }
        }
    }
    image[0] = 244;
    image[1] = 248;
    let removed = adjust_rgba(
        &mut image,
        7,
        7,
        Style {
            background: 14,
            ..Default::default()
        },
    )
    .unwrap();
    assert_eq!(removed, 24);
    assert_eq!(image[3], 0);
    assert_eq!(image[(3 * 7 + 3) * 4 + 3], 255);
    assert_eq!(&image[7 * 4 + 4..7 * 4 + 8], &[12, 12, 12, 255]);
}

#[test]
fn sharpening_is_symmetric_and_alpha_is_retained() {
    let mut image = vec![100; 5 * 5 * 4];
    image[12 * 4..12 * 4 + 3].fill(200);
    adjust_rgba(
        &mut image,
        5,
        5,
        Style {
            sharpness: 1.,
            ..Default::default()
        },
    )
    .unwrap();
    for p in [7, 11, 13, 17] {
        assert_eq!(&image[p * 4..p * 4 + 4], &[75, 75, 75, 100]);
    }
    assert_eq!(&image[48..52], &[255, 255, 255, 100]);
}

#[test]
fn lookup_matches_scalar_for_every_byte_and_ignores_transparent_rgb() {
    let mut input: Vec<u8> = (0..=255u8)
        .flat_map(|i| [i, 255 - i, i.wrapping_mul(61), 255, i, i, i, 0])
        .collect();
    let mut expected = input.clone();
    for (exposure, brightness, contrast, warmth) in [
        (0.4, -0.2, 0.1, 0.25),
        (-1.3, 0.45, -0.5, -0.25),
        (4., 1., 1., 1.),
    ] {
        let style = Style {
            exposure,
            brightness,
            contrast,
            warmth,
            ..Default::default()
        };
        for block in expected.chunks_exact_mut(128 * 4) {
            adjust_rgba(block, 128, 1, style).unwrap();
        }
        adjust_rgba(&mut input, 256, 2, style).unwrap();
        assert_eq!(input, expected);
    }
}

#[test]
fn scanline_flood_matches_pixel_reachability_with_holes_and_thin_runs() {
    let mut seed = 17_u32;
    for h in 1..20 {
        for w in 1..24 {
            let mut image = vec![255; w * h * 4];
            // The frame is white, so the seed color is known. Leave small interior
            // islands, single-pixel connectors and pre-existing transparent pixels.
            for y in 1..h - 1 {
                for x in 1..w - 1 {
                    seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                    let p = 4 * (x + y * w);
                    match (seed >> 24) % 6 {
                        0 => image[p + 3] = 0,
                        1 => image[p + 2] = 230,
                        2 => image[p + 1] = 235,
                        _ => {}
                    }
                }
            }
            let mut reference = image.clone();
            let mut removed = 0;
            let mut reached = vec![false; w * h];
            loop {
                let prior = removed;
                for n in 0..w * h {
                    let x = n % w;
                    let pixel = &mut reference[4 * n..4 * n + 4];
                    if pixel[3] == 0 || pixel[..3].iter().any(|&v| v < 235) {
                        continue;
                    }
                    if x == 0
                        || x + 1 == w
                        || n < w
                        || n + w >= w * h
                        || reached[n - 1]
                        || reached[n + 1]
                        || reached[n - w]
                        || reached[n + w]
                    {
                        reached[n] = true;
                        removed += 1;
                        pixel.fill(0);
                    }
                }
                if removed == prior {
                    break;
                }
            }
            assert_eq!(
                adjust_rgba(
                    &mut image,
                    w,
                    h,
                    Style {
                        background: 20,
                        ..Default::default()
                    }
                ),
                Ok(removed)
            );
            assert_eq!(image, reference, "{w} by {h}");
        }
    }
}
