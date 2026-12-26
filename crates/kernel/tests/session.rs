use previewon_kernel::{Edit::*, Error, MAX_HISTORY, MAX_PAGES, Rect, Session, Source};

fn src(id: u64, count: u32) -> Source {
    Source { id, count }
}
fn session(count: u32) -> Session {
    Session::new(&[src(1, count)], false).unwrap()
}
fn rect() -> Rect {
    Rect {
        x: 0.125,
        y: 0.25,
        width: 0.25,
        height: 0.5,
    }
}

#[test]
fn mixed_pages_keep_geometry_and_identity() {
    let mut s = session(4);
    let original = s.pages().to_vec();
    s.edit(Rotate { at: 2, turns: 1 }).unwrap();
    s.edit(Crop {
        at: 2,
        rect: rect(),
    })
    .unwrap();
    s.edit(Highlight {
        at: 2,
        rects: &[rect(), rect()],
    })
    .unwrap();
    s.edit(Move { from: 2, to: 0 }).unwrap();
    s.edit(Insert {
        at: 1,
        sources: &[src(2, 1), src(3, 2)],
    })
    .unwrap();
    assert_eq!(s.pages().len(), 7);
    assert_eq!(s.pages()[3].offset, 1);
    s.undo().unwrap();
    assert!(s.retains_source(2));
    let p = &s.pages()[0];
    assert_eq!(
        (p.id, p.turns, p.crop, p.highlights.len()),
        (3, 1, rect(), 2)
    );
    s.edit(Duplicate(0)).unwrap();
    assert!(!s.retains_source(2));
    assert!(!s.can_redo());
    assert_eq!(s.pages()[1].id, 8);
    s.edit(ClearHighlights(1)).unwrap();
    assert_eq!(s.pages()[0].highlights.len(), 2);
    let final_pages = s.pages().to_vec();
    while s.can_undo() {
        s.undo().unwrap();
    }
    assert_eq!(s.pages(), original);
    assert!(!s.is_dirty());
    while s.can_redo() {
        s.redo().unwrap();
    }
    assert_eq!(s.pages(), final_pages);
}

#[test]
fn failures_are_atomic_even_mid_batch() {
    assert_eq!(Session::new(&[], false).unwrap_err(), Error::Empty);
    assert_eq!(
        Session::new(&[src(0, 1)], false).unwrap_err(),
        Error::InvalidSource
    );
    let mut s = session(1);
    assert_eq!(s.edit(Remove(0)), Err(Error::LastPage));
    assert_eq!(s.edit(Move { from: 0, to: 1 }), Err(Error::Index));
    assert_eq!(
        s.edit(Insert {
            at: 0,
            sources: &[src(2, 2), src(2, 3)]
        }),
        Err(Error::InvalidSource)
    );
    assert_eq!(
        s.edit(Insert {
            at: 1,
            sources: &[src(2, MAX_PAGES as u32)]
        }),
        Err(Error::TooManyPages)
    );
    for v in [-0.5, f64::INFINITY, f64::NAN, 0., 2.] {
        let bad = Rect { width: v, ..rect() };
        assert_eq!(
            s.edit(Highlight {
                at: 0,
                rects: &[rect(), bad]
            }),
            Err(Error::InvalidRect)
        );
        assert_eq!(s.edit(Crop { at: 0, rect: bad }), Err(Error::InvalidRect));
    }
    assert_eq!(s.pages(), session(1).pages());
    assert!(!s.is_dirty() && !s.can_undo());
    s.edit(Insert {
        at: 1,
        sources: &[src(2, 1)],
    })
    .unwrap();
    assert_eq!(s.pages()[1].id, 2);
}

#[test]
fn saved_revisions_survive_undo_but_not_branching() {
    let mut s = session(2);
    s.edit(Remove(1)).unwrap();
    let r = s.revision();
    assert!(s.mark_saved(r));
    s.undo().unwrap();
    assert!(s.is_dirty());
    assert!(!s.mark_saved(r));
    s.edit(Move { from: 1, to: 1 }).unwrap();
    s.edit(Rotate {
        at: 0,
        turns: i32::MIN,
    })
    .unwrap();
    assert!(s.can_redo());
    s.redo().unwrap();
    assert!(!s.is_dirty());
    s.undo().unwrap();
    s.edit(Remove(0)).unwrap();
    assert_ne!(s.revision(), r);
    assert!(s.is_dirty());
    assert_eq!(s.redo(), Err(Error::NoHistory));
}

#[test]
fn read_only_pages_never_change() {
    let mut s = Session::new(&[src(1, 2)], true).unwrap();
    assert_eq!(s.edit(Rotate { at: 1, turns: 1 }), Err(Error::ReadOnly));
    assert_eq!(s.edit(Remove(0)), Err(Error::ReadOnly));
    assert_eq!(
        s.edit(Insert {
            at: 1,
            sources: &[src(2, 3)]
        }),
        Err(Error::ReadOnly)
    );
    assert_eq!(s.pages().len(), 2);
}

#[test]
fn history_is_bounded_and_releases_discarded_sources() {
    let mut s = Session::new(&[src(1, 1), src(2, 1)], false).unwrap();
    s.edit(Remove(1)).unwrap();
    assert!(s.retains_source(2));
    for _ in 0..MAX_HISTORY {
        s.edit(Rotate { at: 0, turns: -1 }).unwrap();
    }
    assert!(!s.retains_source(2));
    for _ in 0..MAX_HISTORY {
        s.undo().unwrap();
    }
    assert_eq!(s.undo(), Err(Error::NoHistory));
    assert_eq!(s.pages()[0].turns, 0);
}

#[test]
fn crop_maps_all_quarter_turns_and_nested_boxes() {
    for (turns, (x, y, w, h)) in [
        (0.125, 0.25, 0.25, 0.5),
        (0.25, 0.125, 0.5, 0.25),
        (0.625, 0.25, 0.25, 0.5),
        (0.25, 0.625, 0.5, 0.25),
    ]
    .into_iter()
    .enumerate()
    {
        let mapped = Rect::FULL.selection(rect(), turns as u8).unwrap();
        assert_eq!(
            (mapped.x, mapped.y, mapped.width, mapped.height),
            (x, y, w, h)
        );
    }
    assert_eq!(rect().selection(Rect::FULL, 3).unwrap(), rect());
    assert_eq!(rect().selection(rect(), 0).unwrap().width, 0.0625);
}

#[test]
fn deterministic_edit_sequences_round_trip() {
    let mut rng = 99_u32;
    let mut rand = || {
        rng = rng.wrapping_mul(1664525).wrapping_add(1013904223);
        rng as usize
    };
    for _ in 0..100 {
        let mut s = session(6);
        let mut states = vec![(s.revision(), s.pages().to_vec())];
        for _ in 0..75 {
            let n = s.pages().len();
            let at = rand() % n;
            let edit = match rand() % 7 {
                0 if n > 1 => Remove(at),
                1 => Duplicate(at),
                2 => Move {
                    from: at,
                    to: rand() % n,
                },
                3 => Highlight {
                    at,
                    rects: &[Rect::FULL],
                },
                4 => ClearHighlights(at),
                5 => Crop { at, rect: rect() },
                _ => Rotate {
                    at,
                    turns: rand() as i32,
                },
            };
            let i = s.edit(edit).unwrap();
            assert!(i < s.pages().len());
            if states.last().unwrap().0 != s.revision() {
                states.push((s.revision(), s.pages().to_vec()));
            }
        }
        for (v, pages) in states.iter().rev().skip(1) {
            s.undo().unwrap();
            assert_eq!((s.revision(), s.pages()), (*v, pages.as_slice()));
        }
        for (v, pages) in states.iter().skip(1) {
            s.redo().unwrap();
            assert_eq!((s.revision(), s.pages()), (*v, pages.as_slice()));
        }
    }
}

#[test]
fn reuse_check_follows_visible_order_without_conflating_sources() {
    use previewon_kernel::Reuse;
    let mut s = Session::new(&[src(1, 2), src(2, 1)], false).unwrap();
    assert!(s.reused_pages().is_empty());
    s.edit(Duplicate(0)).unwrap();
    s.edit(Move { from: 1, to: 3 }).unwrap();
    s.edit(Rotate { at: 3, turns: 1 }).unwrap();
    assert_eq!(s.reused_pages(), [Reuse { first: 0, again: 3 }]);
    s.edit(Remove(0)).unwrap();
    assert!(s.reused_pages().is_empty());
}

#[test]
fn frozen_review_identifies_the_first_use_and_rejects_bad_keys() {
    use previewon_kernel::{PageRef, Reuse, review_pages};
    let a = PageRef {
        source: 4,
        offset: 2,
    };
    let b = PageRef {
        source: 4,
        offset: 1,
    };
    assert_eq!(
        review_pages(&[a, b, b, a, a]).unwrap(),
        [
            Reuse { first: 1, again: 2 },
            Reuse { first: 0, again: 3 },
            Reuse { first: 0, again: 4 }
        ]
    );
    assert!(review_pages(&[PageRef { source: 0, ..a }]).is_err());
    assert!(
        review_pages(&[PageRef {
            offset: u32::MAX,
            ..a
        }])
        .is_err()
    );
}
