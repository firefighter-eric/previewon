//! Versioned C surface. A session is exclusively owned by its caller and
//! never used concurrently. Nulls, counts and domain errors are checked;
//! the caller guarantees alignment, lifetimes and non-aliasing of buffers.
use previewon_kernel::{Batch, Edit, Error, MAX_MARKS, MAX_PAGES, Page, Rect, Session, Source};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr;
mod layer;

const NULL: i32 = -1;
const LIMIT: i32 = -4;
const INDEX: i32 = -5;
const INVALID: i32 = -10;
const STALE: i32 = -11;

#[repr(C)]
pub struct State {
    revision: u64,
    count: u32,
    dirty: u8,
    read_only: u8,
    can_undo: u8,
    can_redo: u8,
}

#[repr(C)]
pub struct PageInfo {
    id: u64,
    source: u64,
    offset: u32,
    turns: u32,
    highlight_count: u32,
    layer_version: u32,
    crop: Rect,
}

impl From<&Page> for PageInfo {
    fn from(p: &Page) -> Self {
        Self {
            id: p.id,
            source: p.source,
            offset: p.offset,
            turns: p.turns.into(),
            highlight_count: p.highlights.len() as u32,
            layer_version: p.layer.version,
            crop: p.crop,
        }
    }
}

fn code(err: Error) -> i32 {
    match err {
        Error::Empty => -2,
        Error::InvalidSource => -3,
        Error::TooManyPages | Error::TooManyMarks | Error::Exhausted => LIMIT,
        Error::Index => INDEX,
        Error::LastPage => -6,
        Error::NoHistory => -7,
        Error::InvalidRect => -8,
        Error::ReadOnly => -9,
        Error::InvalidMark => INVALID,
    }
}

fn ffi(f: impl FnOnce() -> Result<i32, i32>) -> i32 {
    catch_unwind(AssertUnwindSafe(f))
        .unwrap_or(Err(-99))
        .unwrap_or_else(|n| n)
}

unsafe fn input<'a, T>(data: *const T, count: u32, limit: usize) -> Result<&'a [T], i32> {
    if count == 0 {
        return Ok(&[]);
    }
    if data.is_null() {
        return Err(NULL);
    }
    if count as usize > limit {
        return Err(LIMIT);
    }
    // SAFETY: caller guarantees count initialized elements for the call.
    Ok(unsafe { std::slice::from_raw_parts(data, count as usize) })
}

unsafe fn write<T>(out: *mut T, value: T) -> Result<i32, i32> {
    if out.is_null() {
        return Err(NULL);
    }
    // SAFETY: output may be uninitialized, and is owned by caller.
    unsafe { out.write(value) };
    Ok(0)
}

#[unsafe(no_mangle)]
pub extern "C" fn po_abi_version() -> u32 {
    1
}
#[unsafe(no_mangle)]
pub extern "C" fn po_max_pages() -> u32 {
    MAX_PAGES as u32
}

/// # Safety
/// Supply count source records and writable storage for one new handle.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_create(
    sources: *const Source,
    count: u32,
    read_only: u8,
    out: *mut *mut Session,
) -> i32 {
    ffi(|| unsafe {
        write(out, ptr::null_mut())?;
        let session =
            Session::new(input(sources, count, MAX_PAGES)?, read_only != 0).map_err(code)?;
        write(out, Box::into_raw(Box::new(session)))
    })
}

/// # Safety
/// Pass null or a live handle from po_create exactly once, with no active calls.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_destroy(session: *mut Session) {
    if !session.is_null() {
        drop(unsafe { Box::from_raw(session) });
    }
}

/// # Safety
/// Supply a live handle and one writable state record.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_state(session: *const Session, out: *mut State) -> i32 {
    ffi(|| unsafe {
        let s = session.as_ref().ok_or(NULL)?;
        write(
            out,
            State {
                revision: s.revision(),
                count: s.pages().len() as u32,
                dirty: s.is_dirty().into(),
                read_only: s.is_read_only().into(),
                can_undo: s.can_undo().into(),
                can_redo: s.can_redo().into(),
            },
        )
    })
}

/// # Safety
/// Supply a live handle and capacity writable page records.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_copy_pages(
    session: *const Session,
    out: *mut PageInfo,
    capacity: u32,
) -> i32 {
    ffi(|| unsafe {
        let pages = session.as_ref().ok_or(NULL)?.pages();
        if out.is_null() {
            return Err(NULL);
        }
        if pages.len() > capacity as usize {
            return Err(LIMIT);
        }
        for (i, p) in pages.iter().enumerate() {
            out.add(i).write(p.into());
        }
        Ok(0)
    })
}

/// # Safety
/// Supply a live handle and capacity writable rectangles.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_copy_highlights(
    session: *const Session,
    index: u32,
    out: *mut Rect,
    capacity: u32,
) -> i32 {
    ffi(|| unsafe {
        let marks = &session
            .as_ref()
            .ok_or(NULL)?
            .pages()
            .get(index as usize)
            .ok_or(INDEX)?
            .highlights;
        if marks.is_empty() {
            return Ok(0);
        }
        if out.is_null() {
            return Err(NULL);
        }
        if marks.len() > capacity as usize {
            return Err(LIMIT);
        }
        ptr::copy_nonoverlapping(marks.as_ptr(), out, marks.len());
        Ok(0)
    })
}

/// # Safety
/// Supply a live handle.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_retains_source(session: *const Session, id: u64) -> i32 {
    ffi(|| {
        Ok(unsafe { session.as_ref() }
            .ok_or(NULL)?
            .retains_source(id)
            .into())
    })
}

/// # Safety
/// Supply an exclusively available live handle.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_mark_saved(session: *mut Session, revision: u64) -> i32 {
    ffi(|| {
        if unsafe { session.as_mut() }
            .ok_or(NULL)?
            .mark_saved(revision)
        {
            Ok(0)
        } else {
            Err(STALE)
        }
    })
}

/// # Safety
/// Supply an exclusively available live handle.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_edit(
    session: *mut Session,
    action: u32,
    index: u32,
    destination: u32,
) -> i32 {
    ffi(|| {
        let s = unsafe { session.as_mut() }.ok_or(NULL)?;
        let at = index as usize;
        let focus = match action {
            1 => s.edit(Edit::Move {
                from: at,
                to: destination as usize,
            }),
            2 => s.edit(Edit::Remove(at)),
            3 => s.edit(Edit::Duplicate(at)),
            4 => s.edit(Edit::Rotate { at, turns: -1 }),
            5 => s.edit(Edit::Rotate { at, turns: 1 }),
            6 => s.edit(Edit::ClearHighlights(at)),
            7 => s.undo(),
            8 => s.redo(),
            _ => return Err(INVALID),
        }
        .map_err(code)?;
        Ok(focus as i32)
    })
}

/// # Safety
/// Supply an exclusive handle and count ascending, initialized page positions.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_edit_pages(
    session: *mut Session,
    action: u32,
    indices: *const u32,
    count: u32,
    destination: u32,
) -> i32 {
    ffi(|| unsafe {
        let operation = match action {
            1 => Batch::Move(destination as usize),
            2 => Batch::Remove,
            3 => Batch::Duplicate,
            4 => Batch::Rotate(-1),
            5 => Batch::Rotate(1),
            _ => return Err(INVALID),
        };
        let indices = input(indices, count, MAX_PAGES)?;
        Ok(session
            .as_mut()
            .ok_or(NULL)?
            .edit(Edit::Batch { indices, operation })
            .map_err(code)? as i32)
    })
}

/// # Safety
/// Supply an exclusive handle and count initialized source records.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_insert(
    session: *mut Session,
    index: u32,
    sources: *const Source,
    count: u32,
) -> i32 {
    ffi(|| unsafe {
        let sources = input(sources, count, MAX_PAGES)?;
        Ok(session
            .as_mut()
            .ok_or(NULL)?
            .edit(Edit::Insert {
                at: index as usize,
                sources,
            })
            .map_err(code)? as i32)
    })
}

/// # Safety
/// Supply an exclusively available live handle.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_crop(session: *mut Session, index: u32, rect: Rect) -> i32 {
    ffi(|| {
        Ok(unsafe { session.as_mut() }
            .ok_or(NULL)?
            .edit(Edit::Crop {
                at: index as usize,
                rect,
            })
            .map_err(code)? as i32)
    })
}

/// # Safety
/// Supply an exclusive handle and count initialized normalized rectangles.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_highlight(
    session: *mut Session,
    index: u32,
    rects: *const Rect,
    count: u32,
) -> i32 {
    ffi(|| unsafe {
        let rects = input(rects, count, MAX_MARKS)?;
        Ok(session
            .as_mut()
            .ok_or(NULL)?
            .edit(Edit::Highlight {
                at: index as usize,
                rects,
            })
            .map_err(code)? as i32)
    })
}

/// # Safety
/// Supply one writable rectangle.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_map_selection(
    bounds: Rect,
    selection: Rect,
    turns: u32,
    out: *mut Rect,
) -> i32 {
    ffi(|| unsafe {
        write(
            out,
            bounds
                .checked()
                .map_err(code)?
                .selection(selection, (turns % 4) as u8)
                .map_err(code)?,
        )
    })
}

/// Aligned transfer region for the browser adapter. The largest snapshot is
/// 20,000 records at 64 bytes. A single bounded region also fits a full page
/// of ink, text and mark headers.
#[cfg(target_arch = "wasm32")]
#[unsafe(no_mangle)]
pub extern "C" fn po_buffer_new(bytes: u32) -> *mut u64 {
    if !(1..=192_000_256).contains(&bytes) {
        return ptr::null_mut();
    }
    let words = bytes.div_ceil(8) as usize;
    let mut region = Vec::new();
    if region.try_reserve_exact(words).is_err() {
        return ptr::null_mut();
    }
    region.resize(words, 0u64);
    Box::into_raw(region.into_boxed_slice()).cast()
}

/// # Safety
/// Return a live pointer exactly once with its original requested byte count.
#[cfg(target_arch = "wasm32")]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_buffer_free(buffer: *mut u64, bytes: u32) {
    if !buffer.is_null() {
        let words = bytes.div_ceil(8) as usize;
        let slice = ptr::slice_from_raw_parts_mut(buffer, words);
        drop(unsafe { Box::from_raw(slice) });
    }
}

// Small fixed region retained for the dependency-free ABI smoke harness.
#[cfg(target_arch = "wasm32")]
#[unsafe(no_mangle)]
pub extern "C" fn po_scratch_new() -> *mut [u64; 32] {
    Box::into_raw(Box::new([0; 32]))
}

/// # Safety
/// Only pass a live buffer from po_scratch_new; return it just once.
#[cfg(target_arch = "wasm32")]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_scratch_free(buffer: *mut [u64; 32]) {
    if !buffer.is_null() {
        drop(unsafe { Box::from_raw(buffer) });
    }
}

/// # Safety
/// Supply count initialized POPageRef records and capacity writable POReuse
/// records. A null output with zero capacity queries the required count.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_review_pages(
    pages: *const previewon_kernel::PageRef,
    count: u32,
    out: *mut previewon_kernel::Reuse,
    capacity: u32,
) -> i32 {
    ffi(|| unsafe {
        let pages = input(pages, count, MAX_PAGES)?;
        let pairs = previewon_kernel::review_pages(pages).map_err(code)?;
        if capacity == 0 && out.is_null() {
            return Ok(pairs.len() as i32);
        }
        if pairs.len() > capacity as usize {
            return Err(LIMIT);
        }
        if out.is_null() {
            return Err(NULL);
        }
        ptr::copy_nonoverlapping(pairs.as_ptr(), out, pairs.len());
        Ok(pairs.len() as i32)
    })
}
/// # Safety
/// Provide length writable bytes in pixels, and a valid, independently
/// readable style. The caller retains ownership of both allocations.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_adjust_rgba(
    pixels: *mut u8,
    length: u32,
    width: u32,
    height: u32,
    style: *const previewon_kernel::layer::Style,
) -> i32 {
    ffi(|| {
        if pixels.is_null() || style.is_null() {
            return Err(NULL);
        }
        let (w, h) = (width as usize, height as usize);
        if length as usize != previewon_kernel::raster::rgba_len(w, h).map_err(code)? {
            return Err(LIMIT);
        }
        let style = unsafe { *style };
        let data = unsafe { std::slice::from_raw_parts_mut(pixels, length as usize) };
        Ok(previewon_kernel::raster::adjust_rgba(data, w, h, style).map_err(code)? as i32)
    })
}
