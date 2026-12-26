use previewon_kernel::{Batch, Edit, Error, Session, Source};

fn edit(session: &mut Session, indices: &[u32], operation: Batch) -> Result<usize, Error> {
    session.edit(Edit::Batch { indices, operation })
}

fn book() -> Session {
    Session::new(
        &[
            Source { id: 1, count: 2 },
            Source { id: 2, count: 1 },
            Source { id: 3, count: 3 },
        ],
        false,
    )
    .unwrap()
}

#[test]
fn groups_move_as_one_unit_with_undo_and_redo() {
    let mut s = book();
    let original = s.pages().to_vec();
    assert_eq!(edit(&mut s, &[0, 2, 5], Batch::Move(2)), Ok(2));
    assert_eq!(
        s.pages().iter().map(|p| p.id).collect::<Vec<_>>(),
        [2, 4, 1, 3, 6, 5]
    );
    let moved = s.pages().to_vec();
    assert_eq!(s.undo(), Ok(0));
    assert_eq!(s.pages(), original);
    assert_eq!(s.redo(), Ok(2));
    assert_eq!(s.pages(), moved);
    assert_eq!(edit(&mut s, &[1, 3, 5], Batch::Rotate(-1)), Ok(1));
    assert_eq!(
        s.pages().iter().map(|p| p.turns).collect::<Vec<_>>(),
        [0, 3, 0, 3, 0, 3]
    );
    assert_eq!(edit(&mut s, &[1, 3, 5], Batch::Duplicate), Ok(6));
    assert_eq!(s.pages()[6].id, 7);
    assert_eq!(s.pages()[8].turns, 3);
    assert_eq!(s.undo(), Ok(5));
    assert_eq!(s.undo(), Ok(1));
    assert_eq!(s.pages(), moved);
    assert_eq!(edit(&mut s, &[0, 3, 5], Batch::Remove), Ok(0));
    assert!(s.retains_source(2));
    assert!(s.pages().iter().all(|p| p.source != 2));
    assert_eq!(s.undo(), Ok(0));
    assert_eq!(s.pages(), moved);
}

#[test]
fn invalid_groups_do_not_touch_pages_or_history() {
    let mut s = book();
    let original = s.pages().to_vec();
    for (indices, op) in [
        (vec![], Batch::Remove),
        (vec![1, 1], Batch::Rotate(1)),
        (vec![4, 1], Batch::Duplicate),
        (vec![0, 6], Batch::Duplicate),
        (vec![1, 5], Batch::Move(5)),
        (vec![0, 1, 2, 3, 4, 5], Batch::Remove),
    ] {
        assert!(edit(&mut s, &indices, op).is_err());
    }
    assert_eq!(edit(&mut s, &[3, 4], Batch::Move(3)), Ok(3));
    assert_eq!(s.pages(), original);
    assert!(!s.can_undo());
    assert!(!s.is_dirty());
}

#[test]
fn every_subset_round_trips_in_visible_order() {
    for mask in 1..64 {
        let indices: Vec<u32> = (0..6).filter(|&i| mask & (1 << i) != 0).collect();
        for dest in 0..=(6 - indices.len()) {
            let mut s = book();
            let before = s.pages().to_vec();
            edit(&mut s, &indices, Batch::Move(dest)).unwrap();
            let expected: Vec<u64> = indices.iter().map(|x| *x as u64 + 1).collect();
            assert_eq!(
                s.pages()[dest..dest + indices.len()]
                    .iter()
                    .map(|p| p.id)
                    .collect::<Vec<_>>(),
                expected
            );
            if s.can_undo() {
                s.undo().unwrap();
            }
            assert_eq!(s.pages(), before);
        }
    }
}
