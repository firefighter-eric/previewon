use super::{Edit, INDEX, INVALID, LIMIT, MAX_MARKS, NULL, Rect, Session, code, ffi, input, write};
use previewon_kernel::layer::{
    Kind, MAX_LAYER_BYTES, MAX_LAYER_POINTS, MAX_STROKE_POINTS, MAX_TEXT_BYTES, Mark, Point, Style,
};

#[repr(C)]
pub struct MarkView {
    bounds: Rect,
    weight: f64,
    size: f64,
    kind: u32,
    color: u32,
    text_count: u32,
    point_count: u32,
    text: *const u8,
    points: *const Point,
    fill: u32,
    traits: u32,
}

/// # Safety
/// Supply a live session and writable style. Returns a count or a negative error.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_page_style(
    session: *const Session,
    index: u32,
    out: *mut Style,
) -> i32 {
    ffi(|| unsafe {
        let layer = &session
            .as_ref()
            .ok_or(NULL)?
            .pages()
            .get(index as usize)
            .ok_or(INDEX)?
            .layer;
        write(out, layer.style)?;
        Ok(layer.marks.len() as i32)
    })
}

/// # Safety
/// Supply a live session and writable view. Borrowed buffers expire on mutation.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_get_mark(
    session: *const Session,
    index: u32,
    mark: u32,
    out: *mut MarkView,
) -> i32 {
    ffi(|| unsafe {
        let layer = &session
            .as_ref()
            .ok_or(NULL)?
            .pages()
            .get(index as usize)
            .ok_or(INDEX)?
            .layer;
        let item = layer.marks.get(mark as usize).ok_or(INDEX)?;
        write(
            out,
            MarkView {
                bounds: item.bounds,
                weight: item.weight,
                size: item.size,
                kind: item.kind as u32,
                color: item.color,
                fill: item.fill,
                traits: item.traits,
                text_count: item.text.len() as u32,
                point_count: item.points.len() as u32,
                text: item.text.as_ptr(),
                points: item.points.as_ptr(),
            },
        )
    })
}

/// # Safety
/// Supply an exclusively available session and one readable style.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_set_style(
    session: *mut Session,
    index: u32,
    style: *const Style,
) -> i32 {
    ffi(|| unsafe {
        let value = *style.as_ref().ok_or(NULL)?;
        Ok(session
            .as_mut()
            .ok_or(NULL)?
            .edit(Edit::Style {
                at: index as usize,
                value,
            })
            .map_err(code)? as i32)
    })
}

/// # Safety
/// Supply an exclusively available session and count initialized marks with
/// readable text and point buffers of the lengths declared in their headers.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_splice_marks(
    session: *mut Session,
    index: u32,
    first: u32,
    remove: u32,
    marks: *const MarkView,
    count: u32,
) -> i32 {
    ffi(|| unsafe {
        let headers = input(marks, count, MAX_MARKS)?;
        let mut insert = Vec::with_capacity(headers.len());
        let mut bytes_left = MAX_LAYER_BYTES;
        let mut points_left = MAX_LAYER_POINTS;
        for header in headers {
            bytes_left = bytes_left
                .checked_sub(header.text_count as usize)
                .ok_or(LIMIT)?;
            points_left = points_left
                .checked_sub(header.point_count as usize)
                .ok_or(LIMIT)?;
            let kind = Kind::try_from(header.kind).map_err(code)?;
            let text = input(header.text, header.text_count, MAX_TEXT_BYTES)?;
            let points = input(header.points, header.point_count, MAX_STROKE_POINTS)?;
            insert.push(Mark {
                kind,
                bounds: header.bounds,
                weight: header.weight,
                size: header.size,
                color: header.color,
                fill: header.fill,
                traits: header.traits,
                text: std::str::from_utf8(text).map_err(|_| INVALID)?.to_owned(),
                points: points.to_owned(),
            });
        }
        Ok(session
            .as_mut()
            .ok_or(NULL)?
            .edit(Edit::Marks {
                at: index as usize,
                first: first as usize,
                remove: remove as usize,
                insert: &insert,
            })
            .map_err(code)? as i32)
    })
}

/// # Safety
/// Provide one readable source and a writable destination for a new session.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_create_form(
    source: *const previewon_kernel::Source,
    out: *mut *mut Session,
) -> i32 {
    ffi(|| unsafe {
        write(out, std::ptr::null_mut())?;
        let session = Session::new_form(*source.as_ref().ok_or(NULL)?).map_err(code)?;
        write(out, Box::into_raw(Box::new(session)))
    })
}

/// # Safety
/// Provide a live exclusive form session and a readable UTF-8 value.
/// A null pointer with length zero restores the original field value.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_set_field(
    session: *mut Session,
    index: u32,
    key: u32,
    bytes: *const u8,
    length: u32,
) -> i32 {
    ffi(|| unsafe {
        let value = if bytes.is_null() && length == 0 {
            None
        } else {
            let text = input(bytes, length, MAX_TEXT_BYTES)?;
            Some(std::str::from_utf8(text).map_err(|_| INVALID)?)
        };
        Ok(session
            .as_mut()
            .ok_or(NULL)?
            .edit(Edit::Field {
                at: index as usize,
                key,
                value,
            })
            .map_err(code)? as i32)
    })
}

#[repr(C)]
pub struct FieldView {
    key: u32,
    length: u32,
    text: *const u8,
}

/// # Safety
/// Provide a live session and enough writable output records. Returned
/// strings are borrowed until the next mutation. Use null and 0 to size.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn po_fields(
    session: *const Session,
    index: u32,
    out: *mut FieldView,
    capacity: u32,
) -> i32 {
    ffi(|| unsafe {
        let fields = &session
            .as_ref()
            .ok_or(NULL)?
            .pages()
            .get(index as usize)
            .ok_or(INDEX)?
            .layer
            .fields;
        if capacity == 0 && out.is_null() {
            return Ok(fields.len() as i32);
        }
        if fields.len() > capacity as usize {
            return Err(LIMIT);
        }
        if out.is_null() {
            return Err(NULL);
        }
        for (i, (key, text)) in fields.iter().enumerate() {
            write(
                out.add(i),
                FieldView {
                    key: *key,
                    length: text.len() as u32,
                    text: text.as_ptr(),
                },
            )?;
        }
        Ok(fields.len() as i32)
    })
}
