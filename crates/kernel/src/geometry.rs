//! Rectangles use the unrotated, original crop box as the unit square.
//! The origin is bottom left, even if the host view uses top-left pixels.
use crate::Error;

#[derive(Debug, Clone, Copy, PartialEq)]
#[repr(C)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    pub const FULL: Self = Self {
        x: 0.,
        y: 0.,
        width: 1.,
        height: 1.,
    };

    pub fn checked(self) -> Result<Self, Error> {
        if !(self.x >= 0.
            && self.y >= 0.
            && self.width > 0.
            && self.height > 0.
            && self.x + self.width <= 1. + 1e-9
            && self.y + self.height <= 1. + 1e-9
            && self.x < 1.
            && self.y < 1.)
        {
            return Err(Error::InvalidRect);
        }
        Ok(Self {
            width: self.width.min(1. - self.x),
            height: self.height.min(1. - self.y),
            ..self
        })
    }

    /// Map an upright view-space selection back into the original page.
    pub fn selection(self, selection: Self, clockwise_turns: u8) -> Result<Self, Error> {
        let Self {
            x,
            y,
            width: w,
            height: h,
        } = selection.checked()?;
        let (x, y, width, height) = match clockwise_turns % 4 {
            0 => (x, y, w, h),
            1 => (1. - y - h, x, h, w),
            2 => (1. - x - w, 1. - y - h, w, h),
            _ => (y, 1. - x - w, h, w),
        };
        Self {
            x: self.x + x.max(0.) * self.width,
            y: self.y + y.max(0.) * self.height,
            width: self.width * width,
            height: self.height * height,
        }
        .checked()
    }
}
