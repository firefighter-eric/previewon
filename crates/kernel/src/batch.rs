//! One validated transition for a set of selected page positions.
//! Preserve order and move page storage without copying marks or source bytes.
use super::{Error, MAX_PAGES, Page, Session, Step};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Batch {
    Rotate(i32),
    Remove,
    Duplicate,
    /// Final position of the first selected page. Gaps are closed.
    Move(usize),
}

#[derive(Debug)]
pub(super) enum Change {
    Rotate(Vec<usize>, u8),
    Remove(Vec<usize>),
    Restore(Vec<usize>, Vec<Page>),
    Relocate { from: Vec<usize>, to: Vec<usize> },
}

impl Session {
    pub(super) fn batch(
        &mut self,
        indices: &[u32],
        operation: Batch,
    ) -> Result<Option<Step>, Error> {
        let (&first, &last) = indices.first().zip(indices.last()).ok_or(Error::Empty)?;
        if last as usize >= self.pages.len() || indices.windows(2).any(|a| a[0] >= a[1]) {
            return Err(Error::Index);
        }
        let positions: Vec<_> = indices.iter().map(|&i| i as usize).collect();
        let count = positions.len();
        let change = match operation {
            Batch::Rotate(delta) => {
                let turns = delta.rem_euclid(4) as u8;
                if turns == 0 {
                    return Ok(None);
                }
                Change::Rotate(positions, turns)
            }
            Batch::Remove => {
                if count == self.pages.len() {
                    return Err(Error::LastPage);
                }
                Change::Remove(positions)
            }
            Batch::Duplicate => {
                if count > MAX_PAGES - self.pages.len() {
                    return Err(Error::TooManyPages);
                }
                let new_last = self
                    .last_page
                    .checked_add(count as u64)
                    .ok_or(Error::Exhausted)?;
                let copies = positions
                    .iter()
                    .enumerate()
                    .map(|(i, &index)| {
                        let mut page = self.pages[index].clone();
                        page.id = self.last_page + i as u64 + 1;
                        page
                    })
                    .collect();
                self.last_page = new_last;
                return Ok(Some(Step::Insert(last as usize + 1, copies)));
            }
            Batch::Move(destination) => {
                if destination > self.pages.len() - count {
                    return Err(Error::Index);
                }
                if first as usize == destination && last as usize + 1 == destination + count {
                    return Ok(None);
                }
                Change::Relocate {
                    from: positions,
                    to: (destination..destination + count).collect(),
                }
            }
        };
        Ok(Some(Step::Batch(change)))
    }
}

fn extract(pages: &mut Vec<Page>, indices: &[usize]) -> Vec<Page> {
    let mut positions = indices.iter().peekable();
    let mut selected = Vec::with_capacity(indices.len());
    let mut kept = Vec::with_capacity(pages.len() - indices.len());
    for (index, page) in std::mem::take(pages).into_iter().enumerate() {
        if positions.next_if_eq(&&index).is_some() {
            selected.push(page);
        } else {
            kept.push(page);
        }
    }
    *pages = kept;
    selected
}

fn restore(pages: &mut Vec<Page>, positions: &[usize], selected: Vec<Page>) {
    let mut result = Vec::with_capacity(pages.len() + selected.len());
    let mut other = std::mem::take(pages).into_iter();
    for (&index, page) in positions.iter().zip(selected) {
        let gap = index - result.len();
        result.extend(other.by_ref().take(gap));
        result.push(page);
    }
    result.extend(other);
    *pages = result;
}

impl Change {
    pub(super) fn retains_source(&self, source: u64) -> bool {
        matches!(self, Self::Restore(_, pages) if pages.iter().any(|p| p.source == source))
    }

    pub(super) fn run(self, pages: &mut Vec<Page>) -> (Self, usize) {
        match self {
            Self::Rotate(positions, delta) => {
                let focus = positions[0];
                for &i in &positions {
                    pages[i].turns = (pages[i].turns + delta) % 4;
                }
                (Self::Rotate(positions, 4 - delta), focus)
            }
            Self::Remove(positions) => {
                let removed = extract(pages, &positions);
                let focus = positions[0].min(pages.len() - 1);
                (Self::Restore(positions, removed), focus)
            }
            Self::Restore(positions, items) => {
                let focus = positions[0];
                restore(pages, &positions, items);
                (Self::Remove(positions), focus)
            }
            Self::Relocate { from, to } => {
                let selected = extract(pages, &from);
                restore(pages, &to, selected);
                let focus = to[0];
                (Self::Relocate { from: to, to: from }, focus)
            }
        }
    }
}
