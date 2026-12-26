use previewon_kernel::layer::{Kind, Mark, Point, Style};
use previewon_kernel::{Edit, Error, Rect, Session, Source};
use std::sync::Arc;

fn stroke() -> Mark {
    Mark {
        kind: Kind::Ink,
        color: 0x0584ce,
        fill: 0,
        traits: 0,
        bounds: Rect::FULL,
        weight: 2.5,
        size: 14.,
        text: String::new(),
        points: vec![Point { x: 0.15, y: 0.25 }, Point { x: 0.56, y: 0.8 }],
    }
}
fn insert(at: usize, marks: &[Mark]) -> Edit<'_> {
    Edit::Marks {
        at,
        first: 0,
        remove: 0,
        insert: marks,
    }
}

#[test]
fn duplicated_marks_share_storage_but_edit_independently() {
    let mut s = Session::new(&[Source { id: 1, count: 1 }], false).unwrap();
    s.edit(insert(0, &[stroke()])).unwrap();
    let version = s.pages()[0].layer.version;
    s.edit(Edit::Duplicate(0)).unwrap();
    assert!(Arc::ptr_eq(&s.pages()[0].layer, &s.pages()[1].layer));
    s.edit(Edit::Style {
        at: 1,
        value: Style {
            flip_x: 1,
            bookmarked: 1,
            ..Style::default()
        },
    })
    .unwrap();
    assert_eq!(s.pages()[0].layer.style, Style::default());
    assert!(Arc::ptr_eq(
        &s.pages()[0].layer.marks[0],
        &s.pages()[1].layer.marks[0]
    ));
    s.edit(Edit::Marks {
        at: 1,
        first: 0,
        remove: 1,
        insert: &[],
    })
    .unwrap();
    assert_eq!(s.pages()[0].layer.marks.len(), 1);
    assert!(s.pages()[1].layer.marks.is_empty());
    s.undo().unwrap();
    assert_eq!(s.pages()[1].layer.marks[0].as_ref(), &stroke());
    s.undo().unwrap();
    assert_eq!(s.pages()[1].layer.version, version);
    s.redo().unwrap();
    assert_eq!(s.pages()[1].layer.style.bookmarked, 1);
}

#[test]
fn malformed_layers_never_affect_page_or_history() {
    let mut s = Session::new(&[Source { id: 1, count: 1 }], false).unwrap();
    for broken in [
        Mark {
            color: u32::MAX,
            ..stroke()
        },
        Mark {
            weight: f64::NAN,
            ..stroke()
        },
        Mark {
            points: vec![Point { x: 1.1, y: 0.6 }; 3],
            ..stroke()
        },
        Mark {
            kind: Kind::Text,
            text: "hello".into(),
            ..stroke()
        },
        Mark {
            text: "\0".into(),
            ..stroke()
        },
    ] {
        assert_eq!(
            s.edit(insert(0, &[stroke(), broken])),
            Err(Error::InvalidMark)
        );
    }
    assert_eq!(
        s.edit(Edit::Style {
            at: 0,
            value: Style {
                exposure: f64::INFINITY,
                ..Default::default()
            }
        }),
        Err(Error::InvalidMark)
    );
    assert_eq!(
        s.edit(Edit::Marks {
            at: 0,
            first: 0,
            remove: 1,
            insert: &[]
        }),
        Err(Error::Index)
    );
    assert_eq!(
        s.edit(insert(
            0,
            &[Mark {
                text: "x".repeat(8193),
                ..stroke()
            }]
        )),
        Err(Error::TooManyMarks)
    );
    assert_eq!(s.revision(), 0);
    assert!(s.pages()[0].layer.marks.is_empty());
    assert!(!s.can_undo());
    let mut read = Session::new(&[Source { id: 1, count: 1 }], true).unwrap();
    assert_eq!(read.edit(insert(0, &[stroke()])), Err(Error::ReadOnly));
}

#[test]
fn signature_strokes_are_one_editable_unit() {
    use previewon_kernel::layer::SIGNATURE_CONTINUATION;
    let mut s = Session::new(&[Source { id: 1, count: 1 }], false).unwrap();
    let base = Mark {
        kind: Kind::Signature,
        ..stroke()
    };
    let mut extra = Mark {
        traits: SIGNATURE_CONTINUATION,
        ..base.clone()
    };
    extra.points[0].y = 0.65;
    assert_eq!(
        s.edit(insert(0, std::slice::from_ref(&extra))),
        Err(Error::InvalidMark)
    );
    let wrong = Mark {
        color: 0,
        ..extra.clone()
    };
    assert_eq!(
        s.edit(insert(0, &[base.clone(), wrong])),
        Err(Error::InvalidMark)
    );
    assert_eq!(
        s.edit(insert(0, &[stroke(), extra.clone()])),
        Err(Error::InvalidMark)
    );
    s.edit(insert(0, &[base, extra])).unwrap();
    let old = s.pages()[0].layer.clone();
    for (first, remove) in [(0, 1), (1, 1), (1, 0)] {
        assert_eq!(
            s.edit(Edit::Marks {
                at: 0,
                first,
                remove,
                insert: &[stroke()]
            }),
            Err(Error::InvalidMark)
        );
        assert_eq!(s.pages()[0].layer, old);
    }
    s.edit(Edit::Marks {
        at: 0,
        first: 0,
        remove: 2,
        insert: &[],
    })
    .unwrap();
    assert!(s.pages()[0].layer.marks.is_empty());
    s.undo().unwrap();
    assert_eq!(s.pages()[0].layer, old);
}
