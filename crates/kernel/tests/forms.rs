use previewon_kernel::{Edit, Error, Session, Source};

#[test]
fn form_edits_restore_and_do_not_expose_structural_changes() {
    let s = Source { id: 1, count: 2 };
    let mut doc = Session::new_form(s).unwrap();
    assert_eq!(doc.edit(Edit::Duplicate(0)), Err(Error::ReadOnly));
    let write = |key, value| Edit::Field { at: 1, key, value };
    doc.edit(write(2, Some("中文"))).unwrap();
    doc.edit(write(1, Some(""))).unwrap();
    assert_eq!(doc.pages()[1].layer.fields[0].0, 1);
    let rev = doc.revision();
    doc.edit(write(2, Some("中文"))).unwrap();
    assert_eq!(doc.revision(), rev);
    doc.edit(write(2, None)).unwrap();
    assert_eq!(doc.pages()[1].layer.fields.len(), 1);
    doc.undo().unwrap();
    assert_eq!(doc.pages()[1].layer.fields[1].1.as_ref(), "中文");
    assert_eq!(doc.edit(write(1, Some("x\0y"))), Err(Error::InvalidMark));
    assert!(doc.can_redo());
    doc.redo().unwrap();
    assert_eq!(doc.pages()[1].layer.fields[0].1.as_ref(), "");
    assert_eq!(doc.edit(write(0, Some("bad"))), Err(Error::InvalidMark));
    assert!(doc.pages()[0].layer.fields.is_empty());
    for locked in [false, true] {
        let mut ordinary = Session::new(&[s], locked).unwrap();
        assert_eq!(ordinary.edit(write(1, Some("field"))), Err(Error::ReadOnly));
        assert_eq!(ordinary.revision(), 0);
    }
}
