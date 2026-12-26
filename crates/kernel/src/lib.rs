//! The kernel owns page identity, geometry, edits and history. It never opens
//! files, parses untrusted bytes, or depends on a platform graphics framework.
#![forbid(unsafe_code)]

mod batch;
mod geometry;
pub mod layer;
pub mod raster;
use layer::{Layer, Mark, Style};
use std::sync::Arc;
mod review;
pub use batch::Batch;
pub use geometry::Rect;
pub use review::{PageRef, Reuse, review_pages};

use std::collections::VecDeque;

pub const MAX_PAGES: usize = 20_000;
pub const MAX_HISTORY: usize = 100;
pub const MAX_MARKS: usize = 2_048;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    Empty,
    InvalidSource,
    TooManyPages,
    Index,
    LastPage,
    NoHistory,
    InvalidRect,
    InvalidMark,
    ReadOnly,
    TooManyMarks,
    Exhausted,
}

#[derive(Debug, Clone, Copy)]
#[repr(C)]
pub struct Source {
    /// Positive, strictly increasing within the lifetime of a session.
    pub id: u64,
    pub count: u32,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Page {
    pub id: u64,
    pub source: u64,
    pub offset: u32,
    /// Quarter turns clockwise, relative to the page's intrinsic orientation.
    pub turns: u8,
    pub crop: Rect,
    pub highlights: Vec<Rect>,
    pub layer: Arc<Layer>,
}

#[derive(Debug)]
pub enum Edit<'a> {
    /// Field keys are local to the one form. None restores the source value.
    Field {
        at: usize,
        key: u32,
        value: Option<&'a str>,
    },
    Batch {
        indices: &'a [u32],
        operation: Batch,
    },
    Insert {
        at: usize,
        sources: &'a [Source],
    },
    Remove(usize),
    Duplicate(usize),
    /// Both indices refer to final positions, not insertion gaps.
    Move {
        from: usize,
        to: usize,
    },
    Rotate {
        at: usize,
        turns: i32,
    },
    Crop {
        at: usize,
        rect: Rect,
    },
    Highlight {
        at: usize,
        rects: &'a [Rect],
    },
    ClearHighlights(usize),
    Marks {
        at: usize,
        first: usize,
        remove: usize,
        insert: &'a [Mark],
    },
    Style {
        at: usize,
        value: Style,
    },
}

// Applying a step consumes it and returns its inverse. A reordering operation
// never clones pages, a history entry never owns a PDF or decoded image.
#[derive(Debug)]
enum Step {
    Batch(batch::Change),
    Insert(usize, Vec<Page>),
    Remove(usize, usize),
    Move(usize, usize),
    Turns(usize, u8),
    Crop(usize, Rect),
    Add(usize, Vec<Rect>),
    Strip(usize, usize),
    Layer(usize, Arc<Layer>),
}

impl Step {
    fn run(self, pages: &mut Vec<Page>) -> (Self, usize) {
        match self {
            Self::Batch(change) => {
                let (inverse, focus) = change.run(pages);
                (Self::Batch(inverse), focus)
            }
            Self::Insert(i, add) => {
                let count = add.len();
                pages.splice(i..i, add);
                (Self::Remove(i, count), i)
            }
            Self::Remove(i, count) => {
                let old = pages.drain(i..i + count).collect();
                (Self::Insert(i, old), i.min(pages.len() - 1))
            }
            Self::Move(from, to) => {
                if from < to {
                    pages[from..=to].rotate_left(1)
                } else {
                    pages[to..=from].rotate_right(1)
                }
                (Self::Move(to, from), to)
            }
            Self::Turns(i, turns) => {
                let old = std::mem::replace(&mut pages[i].turns, turns);
                (Self::Turns(i, old), i)
            }
            Self::Layer(i, layer) => {
                let previous = std::mem::replace(&mut pages[i].layer, layer);
                (Self::Layer(i, previous), i)
            }
            Self::Crop(i, rect) => {
                let old = std::mem::replace(&mut pages[i].crop, rect);
                (Self::Crop(i, old), i)
            }
            Self::Add(i, rects) => {
                let count = rects.len();
                pages[i].highlights.extend(rects);
                (Self::Strip(i, count), i)
            }
            Self::Strip(i, count) => {
                let marks = &mut pages[i].highlights;
                (Self::Add(i, marks.split_off(marks.len() - count)), i)
            }
        }
    }
}

#[derive(Debug)]
struct History {
    step: Step,
    revision: u64,
}

#[derive(Debug)]
pub struct Session {
    pages: Vec<Page>,
    last_source: u64,
    last_page: u64,
    revision: u64,
    generation: u64,
    saved: u64,
    read_only: bool,
    form_only: bool,
    undo: VecDeque<History>,
    redo: Vec<History>,
}

impl Session {
    pub fn new(sources: &[Source], read_only: bool) -> Result<Self, Error> {
        let mut session = Self {
            pages: Vec::new(),
            last_source: 0,
            last_page: 0,
            revision: 0,
            generation: 0,
            saved: 0,
            read_only,
            form_only: false,
            undo: VecDeque::new(),
            redo: Vec::new(),
        };
        session.pages = session.import(sources)?;
        Ok(session)
    }

    /// Forms retain their page tree, widgets and field identities. This
    /// session only records changes to the allowed document's field values.
    pub fn new_form(source: Source) -> Result<Self, Error> {
        let mut session = Self::new(&[source], false)?;
        session.form_only = true;
        Ok(session)
    }

    fn import(&mut self, sources: &[Source]) -> Result<Vec<Page>, Error> {
        if sources.is_empty() {
            return Err(Error::Empty);
        }
        let mut total = 0usize;
        let mut last_source = self.last_source;
        for source in sources {
            if source.id <= last_source || source.count == 0 {
                return Err(Error::InvalidSource);
            }
            last_source = source.id;
            if source.count as usize > MAX_PAGES - self.pages.len() - total {
                return Err(Error::TooManyPages);
            }
            total += source.count as usize;
        }
        let last_page = self
            .last_page
            .checked_add(total as u64)
            .ok_or(Error::Exhausted)?;
        let mut pages = Vec::with_capacity(total);
        let empty_layer = Arc::new(Layer::default());
        for source in sources {
            for offset in 0..source.count {
                pages.push(Page {
                    id: self.last_page + pages.len() as u64 + 1,
                    source: source.id,
                    offset,
                    turns: 0,
                    crop: Rect::FULL,
                    highlights: Vec::new(),
                    layer: empty_layer.clone(),
                });
            }
        }
        self.last_source = last_source;
        self.last_page = last_page;
        Ok(pages)
    }

    pub fn pages(&self) -> &[Page] {
        &self.pages
    }
    pub fn revision(&self) -> u64 {
        self.revision
    }
    pub fn is_read_only(&self) -> bool {
        self.read_only
    }
    pub fn is_dirty(&self) -> bool {
        self.saved != self.revision
    }
    pub fn can_undo(&self) -> bool {
        !self.undo.is_empty()
    }
    pub fn can_redo(&self) -> bool {
        !self.redo.is_empty()
    }

    /// Acknowledge exactly the version that made it to disk.
    pub fn mark_saved(&mut self, revision: u64) -> bool {
        if revision != self.revision {
            return false;
        }
        self.saved = revision;
        true
    }

    /// Includes removed pages reachable by undo/redo, for adapter resource cleanup.
    pub fn retains_source(&self, source: u64) -> bool {
        let contains = |pages: &[Page]| pages.iter().any(|p| p.source == source);
        contains(&self.pages)
            || self.undo.iter().chain(&self.redo).any(|h| match &h.step {
                Step::Insert(_, pages) => contains(pages),
                Step::Batch(change) => change.retains_source(source),
                _ => false,
            })
    }

    fn page(&self, i: usize) -> Result<&Page, Error> {
        self.pages.get(i).ok_or(Error::Index)
    }

    pub fn edit(&mut self, edit: Edit<'_>) -> Result<usize, Error> {
        if self.read_only || self.form_only != matches!(edit, Edit::Field { .. }) {
            return Err(Error::ReadOnly);
        }
        let next = self.generation.checked_add(1).ok_or(Error::Exhausted)?;
        let step = match edit {
            Edit::Batch { indices, operation } => match self.batch(indices, operation)? {
                Some(step) => step,
                None => return Ok(indices[0] as usize),
            },
            Edit::Insert { at, sources } => {
                if at > self.pages.len() {
                    return Err(Error::Index);
                }
                Step::Insert(at, self.import(sources)?)
            }
            Edit::Remove(i) => {
                self.page(i)?;
                if self.pages.len() == 1 {
                    return Err(Error::LastPage);
                }
                Step::Remove(i, 1)
            }
            Edit::Duplicate(i) => {
                if self.pages.len() == MAX_PAGES {
                    return Err(Error::TooManyPages);
                }
                let mut page = self.page(i)?.clone();
                self.last_page = self.last_page.checked_add(1).ok_or(Error::Exhausted)?;
                page.id = self.last_page;
                Step::Insert(i + 1, vec![page])
            }
            Edit::Move { from, to } => {
                self.page(from)?;
                self.page(to)?;
                if from == to {
                    return Ok(to);
                }
                Step::Move(from, to)
            }
            Edit::Rotate { at, turns } => {
                let old = self.page(at)?.turns;
                let new = (old + turns.rem_euclid(4) as u8) % 4;
                if old == new {
                    return Ok(at);
                }
                Step::Turns(at, new)
            }
            Edit::Crop { at, rect } => {
                let old = self.page(at)?.crop;
                let rect = rect.checked()?;
                if old == rect {
                    return Ok(at);
                }
                Step::Crop(at, rect)
            }
            Edit::Highlight { at, rects } => {
                let page = self.page(at)?;
                if rects.len() > MAX_MARKS - page.highlights.len() {
                    return Err(Error::TooManyMarks);
                }
                if rects.is_empty() {
                    return Ok(at);
                }
                let valid = rects
                    .iter()
                    .map(|r| r.checked())
                    .collect::<Result<_, _>>()?;
                Step::Add(at, valid)
            }
            Edit::Style { at, .. } | Edit::Marks { at, .. } | Edit::Field { at, .. } => {
                let old = &self.page(at)?.layer;
                let mut new = match edit {
                    Edit::Style { value, .. } => old.styled(value)?,
                    Edit::Field { key, value, .. } => old.with_field(key, value)?,
                    Edit::Marks {
                        first,
                        remove,
                        insert,
                        ..
                    } => old.splice(first, remove, insert)?,
                    _ => unreachable!(),
                };
                if **old == new {
                    return Ok(at);
                }
                new.version = u32::try_from(next).map_err(|_| Error::Exhausted)?;
                Step::Layer(at, Arc::new(new))
            }
            Edit::ClearHighlights(at) => {
                let count = self.page(at)?.highlights.len();
                if count == 0 {
                    return Ok(at);
                }
                Step::Strip(at, count)
            }
        };
        let (step, focus) = step.run(&mut self.pages);
        self.redo.clear();
        if self.undo.len() == MAX_HISTORY {
            self.undo.pop_front();
        }
        self.undo.push_back(History {
            step,
            revision: self.revision,
        });
        self.revision = next;
        self.generation = next;
        Ok(focus)
    }

    fn replay(&mut self, history: History) -> (History, usize) {
        let (step, focus) = history.step.run(&mut self.pages);
        let revision = std::mem::replace(&mut self.revision, history.revision);
        (History { step, revision }, focus)
    }

    pub fn undo(&mut self) -> Result<usize, Error> {
        let entry = self.undo.pop_back().ok_or(Error::NoHistory)?;
        let (redo, focus) = self.replay(entry);
        self.redo.push(redo);
        Ok(focus)
    }

    pub fn redo(&mut self) -> Result<usize, Error> {
        let entry = self.redo.pop().ok_or(Error::NoHistory)?;
        let (undo, focus) = self.replay(entry);
        self.undo.push_back(undo);
        Ok(focus)
    }
}
