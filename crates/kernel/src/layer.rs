//! Portable, non-destructive page decorations. Layer versions belong to one
//! session. Duplicating a page shares its immutable strokes and text until edited.
use crate::{Error, MAX_MARKS, Rect};
use std::sync::Arc;

/// Additional strokes of a single signature share its bounds and appearance.
pub const SIGNATURE_CONTINUATION: u32 = 1 << 4;
pub const MAX_STROKE_POINTS: usize = 16_384;
pub const MAX_TEXT_BYTES: usize = 8192;
pub const MAX_LAYER_POINTS: usize = 262_144;
pub const MAX_LAYER_BYTES: usize = 524_288;

#[derive(Debug, Clone, Copy, PartialEq)]
#[repr(C)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u32)]
pub enum Kind {
    Highlight = 1,
    Underline,
    StrikeOut,
    Rectangle,
    Ellipse,
    Line,
    Arrow,
    Ink,
    Text,
    Note,
    Signature,
    Star,
    Polygon,
}

impl TryFrom<u32> for Kind {
    type Error = Error;
    fn try_from(value: u32) -> Result<Self, Error> {
        use Kind::*;
        Ok(match value {
            1 => Highlight,
            2 => Underline,
            3 => StrikeOut,
            4 => Rectangle,
            5 => Ellipse,
            6 => Line,
            7 => Arrow,
            8 => Ink,
            9 => Text,
            10 => Note,
            11 => Signature,
            12 => Star,
            13 => Polygon,
            _ => return Err(Error::InvalidMark),
        })
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct Mark {
    pub kind: Kind,
    /// Opaque sRGB, 0xRRGGBB. Highlight opacity is a rendering policy.
    pub color: u32,
    /// Zero for no fill, otherwise 0x01RRGGBB.
    pub fill: u32,
    /// Bits 0/1 select bold/italic. Bits 2/3 encode left, center, right.
    /// Signature strokes after the first also set bit 4.
    pub traits: u32,
    pub bounds: Rect,
    pub weight: f64,
    pub size: f64,
    pub text: String,
    /// Absolute positions in the original unrotated unit square.
    pub points: Vec<Point>,
}

impl Mark {
    fn validate(&self) -> Result<(), Error> {
        self.bounds.checked()?;
        if self.color > 0xFF_FFFF
            || (self.fill != 0 && !(0x0100_0000..=0x01FF_FFFF).contains(&self.fill))
            || (self.traits & !SIGNATURE_CONTINUATION) > 11
            || (self.kind != Kind::Signature && self.traits & SIGNATURE_CONTINUATION != 0)
            || !(0.1..=128.).contains(&self.weight)
            || !(4.0..=512.).contains(&self.size)
            || self.text.contains('\0')
        {
            return Err(Error::InvalidMark);
        }
        if self.points.len() > MAX_STROKE_POINTS || self.text.len() > MAX_TEXT_BYTES {
            return Err(Error::TooManyMarks);
        }
        let length = self.points.len();
        let valid = match self.kind {
            Kind::Line | Kind::Arrow => length == 2,
            Kind::Ink | Kind::Signature => length >= 2,
            Kind::Polygon => length >= 3,
            Kind::Note | Kind::Text => length == 0 && !self.text.trim().is_empty(),
            _ => length == 0,
        };
        let b = self.bounds;
        if !valid
            || !self.points.iter().all(|p| {
                (0.0..=1.0).contains(&p.x)
                    && (0.0..=1.0).contains(&p.y)
                    && p.x >= b.x - 1e-9
                    && p.x <= b.x + b.width + 1e-9
                    && p.y >= b.y - 1e-9
                    && p.y <= b.y + b.height + 1e-9
            })
        {
            return Err(Error::InvalidMark);
        }
        Ok(())
    }
}

/// Delta controls, with zero meaning an unchanged image.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
#[repr(C)]
pub struct Style {
    pub exposure: f64,
    pub brightness: f64,
    pub contrast: f64,
    pub saturation: f64,
    pub warmth: f64,
    pub sharpness: f64,
    pub flip_x: u8,
    pub flip_y: u8,
    pub bookmarked: u8,
    /// RGB tolerance for the edge-connected background. Zero disables removal.
    pub background: u8,
}

impl Style {
    pub(crate) fn validate(&self) -> Result<(), Error> {
        if !(-4.0..=4.0).contains(&self.exposure)
            || ![self.brightness, self.contrast, self.saturation, self.warmth]
                .iter()
                .all(|n| (-1.0..=1.0).contains(n))
            || !(0.0..=2.0).contains(&self.sharpness)
            || self.flip_x > 1
            || self.flip_y > 1
            || self.bookmarked > 1
            || self.background > 150
        {
            return Err(Error::InvalidMark);
        }
        Ok(())
    }
}

#[derive(Debug, Clone, PartialEq, Default)]
pub struct Layer {
    /// Nonzero versions are never reused by another edit in this session.
    pub version: u32,
    pub marks: Vec<Arc<Mark>>,
    pub style: Style,
    /// Sorted by a file-local ID assigned by the host, without file names or paths.
    pub fields: Vec<(u32, Arc<str>)>,
}

pub(crate) fn checked_size<'a>(marks: impl Iterator<Item = &'a Mark>) -> Result<(), Error> {
    let mut points = 0;
    let mut text = 0;
    for mark in marks {
        points += mark.points.len();
        text += mark.text.len();
        if points > MAX_LAYER_POINTS || text > MAX_LAYER_BYTES {
            return Err(Error::TooManyMarks);
        }
    }
    Ok(())
}

impl Layer {
    pub(crate) fn with_field(&self, key: u32, value: Option<&str>) -> Result<Self, Error> {
        if key == 0 || value.is_some_and(|s| s.contains('\0')) {
            return Err(Error::InvalidMark);
        }
        let mut layer = self.clone();
        let index = layer.fields.binary_search_by_key(&key, |entry| entry.0);
        if let Some(s) = value {
            if s.len() > MAX_TEXT_BYTES {
                return Err(Error::TooManyMarks);
            }
            match index {
                Ok(i) => layer.fields[i].1 = Arc::from(s),
                Err(i) => layer.fields.insert(i, (key, Arc::from(s))),
            }
            if layer.fields.len() > MAX_MARKS
                || layer
                    .fields
                    .iter()
                    .map(|entry| entry.1.len())
                    .sum::<usize>()
                    > MAX_LAYER_BYTES
            {
                return Err(Error::TooManyMarks);
            }
        } else if let Ok(i) = index {
            layer.fields.remove(i);
        }
        Ok(layer)
    }

    pub(crate) fn styled(&self, value: Style) -> Result<Self, Error> {
        value.validate()?;
        Ok(Self {
            style: value,
            ..self.clone()
        })
    }

    pub(crate) fn splice(
        &self,
        first: usize,
        remove: usize,
        insert: &[Mark],
    ) -> Result<Self, Error> {
        if first > self.marks.len() || remove > self.marks.len() - first {
            return Err(Error::Index);
        }
        if insert.len() > MAX_MARKS - (self.marks.len() - remove) {
            return Err(Error::TooManyMarks);
        }
        // Both boundaries must fall between complete marks. A host cannot
        // partially move/delete a signature or append a stray continuation.
        for boundary in [first, first + remove] {
            if self
                .marks
                .get(boundary)
                .is_some_and(|m| m.traits & SIGNATURE_CONTINUATION != 0)
            {
                return Err(Error::InvalidMark);
            }
        }
        for (i, mark) in insert.iter().enumerate() {
            mark.validate()?;
            if mark.traits & SIGNATURE_CONTINUATION != 0 {
                if i == 0 {
                    return Err(Error::InvalidMark);
                }
                let previous = &insert[i - 1];
                if previous.kind != Kind::Signature
                    || mark.bounds != previous.bounds
                    || mark.color != previous.color
                    || mark.weight != previous.weight
                    || mark.fill != previous.fill
                    || mark.size != previous.size
                    || (mark.traits ^ previous.traits) & !SIGNATURE_CONTINUATION != 0
                {
                    return Err(Error::InvalidMark);
                }
            }
        }
        checked_size(
            self.marks[..first]
                .iter()
                .chain(&self.marks[first + remove..])
                .map(AsRef::as_ref)
                .chain(insert),
        )?;
        let mut updated = self.clone();
        updated
            .marks
            .splice(first..first + remove, insert.iter().cloned().map(Arc::new));
        Ok(updated)
    }
}
