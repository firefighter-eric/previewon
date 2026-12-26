//! Detect repeated input pages, even after reordering or editing. The host
//! may group byte-identical inputs before submitting a frozen snapshot.
use super::{Error, MAX_PAGES, Session};
use std::collections::HashMap;

#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
#[repr(C)]
pub struct PageRef {
    pub source: u64,
    pub offset: u32,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
#[repr(C)]
pub struct Reuse {
    pub first: u32,
    pub again: u32,
}

impl Session {
    pub fn reused_pages(&self) -> Vec<Reuse> {
        pairs(self.pages().iter().map(|p| PageRef {
            source: p.source,
            offset: p.offset,
        }))
    }
}

pub fn review_pages(pages: &[PageRef]) -> Result<Vec<Reuse>, Error> {
    if pages.len() > MAX_PAGES {
        return Err(Error::TooManyPages);
    }
    if pages
        .iter()
        .any(|p| p.source == 0 || p.offset as usize >= MAX_PAGES)
    {
        return Err(Error::InvalidSource);
    }
    Ok(pairs(pages.iter().copied()))
}

fn pairs(pages: impl Iterator<Item = PageRef>) -> Vec<Reuse> {
    let mut first = HashMap::new();
    let mut matches = Vec::new();
    for (index, page) in pages.enumerate() {
        let index = index as u32;
        let previous = *first.entry(page).or_insert(index);
        if previous != index {
            matches.push(Reuse {
                first: previous,
                again: index,
            });
        }
    }
    matches
}
