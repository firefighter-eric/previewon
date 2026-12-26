use previewon_kernel::{Edit, Session, Source};

#[test]
fn portable_edit_trace() {
    let mut session = Session::new(&[Source { id: 1, count: 4 }], false).unwrap();
    let trace = include_str!("../../../tests/contracts/page-edits.tsv");
    for line in trace.lines().filter(|row| !row.starts_with('#')) {
        let fields: Vec<_> = line.split('\t').collect();
        assert_eq!(fields.len(), 7, "{line}");
        let at = fields[1].parse().unwrap();
        let result = match fields[0] {
            "right" => session.edit(Edit::Rotate { at, turns: 1 }),
            "left" => session.edit(Edit::Rotate { at, turns: -1 }),
            "move" => session.edit(Edit::Move {
                from: at,
                to: fields[2].parse().unwrap(),
            }),
            "remove" => session.edit(Edit::Remove(at)),
            "duplicate" => session.edit(Edit::Duplicate(at)),
            "undo" => session.undo(),
            "redo" => session.redo(),
            op => panic!("Unknown action {op}"),
        };
        assert_eq!(result.unwrap().to_string(), fields[3], "{line}");
        assert_eq!(session.revision().to_string(), fields[4], "{line}");
        let ids: Vec<_> = session.pages().iter().map(|p| p.id.to_string()).collect();
        let turns: Vec<_> = session
            .pages()
            .iter()
            .map(|p| p.turns.to_string())
            .collect();
        assert_eq!(ids.join(","), fields[5], "{line}");
        assert_eq!(turns.join(","), fields[6], "{line}");
    }
}
