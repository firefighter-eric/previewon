import { test } from 'node:test'
import { strict as assert } from 'node:assert'
import { readFileSync } from 'node:fs'
import { Kernel, instantiate, neutral, FULL } from '../../../bindings/wasm/kernel.ts'
import { wasm } from '../tools/modules.mjs'
const api = await instantiate(readFileSync(wasm))
test('The browser reproduces the shared desktop edit trace', () => {
  const session = new Kernel(api, [{ id: 1, count: 4 }])
  try {
    const trace = readFileSync(new URL('../../../tests/contracts/page-edits.tsv', import.meta.url), 'utf8')
    for (const line of trace.trim().split(/\r?\n/)) {
      if (!line || line[0] === '#') continue
      const [name, at, to, focus, revision, ids, turns] = line.split('\t')
      assert.equal(session.edit(name, +at, +to), +focus)
      const state = session.snapshot()
      assert.equal(state.revision, +revision)
      assert.equal(state.pages.map((p) => p.id).join(), ids)
      assert.equal(state.pages.map((p) => p.turns).join(), turns)
    }
  } finally {
    session.dispose()
  }
})
test('Wasm grows the transfer region, keeps UTF-8, replays selected pages and restores crop', () => {
  const session = new Kernel(api, [{ id: 1, count: 1200 }])
  try {
    const bounds = session.map(FULL, { x: 0.1, y: 0.2, width: 0.4, height: 0.3 }, 1)
    assert.deepEqual(bounds, { x: 0.5, y: 0.1, width: 0.3, height: 0.4 })
    session.crop(0, bounds)
    const base = {
      bounds: FULL,
      text: '中文注解',
      points: [],
      kind: 'note',
      weight: 2,
      size: 19,
      color: 0xd43333,
      fill: 0x01abcdff,
      traits: 1,
    }
    const ink = {
      ...base,
      kind: 'ink',
      text: '',
      points: Array.from({ length: 8192 }, (_, i) => ({ x: i / 8192, y: 0.4 })),
    }
    session.splice(0, 0, 0, [ink, base])
    session.style(0, { ...neutral, bookmarked: true, contrast: 0.125 })
    const p = session.snapshot().pages[0]
    assert.deepEqual(p.layer.marks, [ink, base])
    assert.equal(p.layer.style.bookmarked, true)
    assert.equal(p.layer.style.contrast, 0.125)
    assert.deepEqual(p.crop, bounds)
    session.batch('move', [0, 3, 90], 5)
    assert.deepEqual(
      session
        .snapshot()
        .pages.slice(5, 8)
        .map((x) => x.offset),
      [0, 3, 90],
    )
    session.edit('undo')
    session.batch('duplicate', [0, 6])
    session.splice(7, 0, 1, [])
    const page = session.snapshot().pages
    assert.equal(page[7].layer.marks.length, 1)
    assert.equal(page[0].layer.marks.length, 2)
    assert.throws(() => session.batch('remove', [5, 5]))
    assert.throws(() => session.edit('move', 1, -2))
    session.insert(0, [{ id: 2, count: 8 }])
    assert.ok(session.retains(2))
    session.edit('undo')
    assert.ok(session.retains(2))
    session.edit('right', 20)
    assert.ok(!session.retains(2))
  } finally {
    session.dispose()
  }
})
test('A form-only Wasm handle distinguishes cleared, empty and unchanged field values', () => {
  const k = new Kernel(api, [{ id: 1, count: 2 }], false, true)
  try {
    assert.throws(() => k.edit('left'))
    k.field(1, 1, '内容')
    k.field(1, 2, '')
    assert.deepEqual(
      [...k.snapshot().pages[1].layer.fields],
      [
        [1, '内容'],
        [2, ''],
      ],
    )
    k.field(1, 1, undefined)
    assert.deepEqual([...k.snapshot().pages[1].layer.fields], [[2, '']])
    k.edit('undo')
    assert.equal(k.snapshot().pages[1].layer.fields.get(1), '内容')
    assert.throws(() => k.field(1, 3, 'x'.repeat(8193)))
    assert.throws(() => k.field(0, 0, 'value'))
  } finally {
    k.dispose()
  }
})
test('Rust review handles 1,200 repeated references and equivalent source files without mutating history', () => {
  const session = new Kernel(api, [
    { id: 1, count: 1200 },
    { id: 2, count: 1200 },
  ])
  try {
    const state = session.snapshot()
    assert.deepEqual(session.review(state.pages), [])
    const pairs = session.review(state.pages, new Map([[2, 1]]))
    assert.equal(pairs.length, 1200)
    assert.deepEqual(pairs.at(-1), { first: 1199, again: 2399 })
    assert.equal(session.snapshot().revision, state.revision)
    assert.throws(() => session.review(state.pages, new Map([[1, 0]])))
    assert.deepEqual(session.review(state.pages), [])
  } finally {
    session.dispose()
  }
})
test('A grouped signature retains pen lifts and uses one logical index across replacements', () => {
  const k = new Kernel(api, [{ id: 1, count: 1 }])
  const mark = {
    kind: 'signature',
    color: 0,
    fill: 0,
    traits: 0,
    weight: 2,
    size: 14,
    bounds: FULL,
    text: '',
    strokeLengths: [2, 3],
    points: [
      { x: 0, y: 0 },
      { x: 1, y: 0 },
      { x: 0, y: 1 },
      { x: 0.5, y: 0.5 },
      { x: 1, y: 1 },
    ],
  }
  const note = {
    kind: 'note',
    color: 0xffff00,
    fill: 0,
    traits: 0,
    weight: 1,
    size: 14,
    bounds: FULL,
    text: '后面的文字',
    points: [],
  }
  try {
    k.splice(0, 0, 0, [mark, note])
    k.splice(0, 1, 1, [{ ...note, text: '改动' }])
    assert.deepEqual(k.snapshot().pages[0].layer.marks, [mark, { ...note, text: '改动' }])
    k.splice(0, 0, 1, [{ ...mark, color: 0xff0000 }])
    assert.equal(k.snapshot().pages[0].layer.marks[0].color, 0xff0000)
    k.splice(0, 0, 1, [])
    assert.deepEqual(k.snapshot().pages[0].layer.marks, [{ ...note, text: '改动' }])
    k.edit('undo')
    k.edit('undo')
    k.edit('undo')
    assert.deepEqual(k.snapshot().pages[0].layer.marks, [mark, note])
    assert.throws(() => k.splice(0, 0, 1, [{ ...mark, strokeLengths: [2, 2] }]))
  } finally {
    k.dispose()
  }
})
