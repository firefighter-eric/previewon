import { test } from 'node:test'
import { strict as assert } from 'node:assert'
import { frame, toPage, toView, range } from '../src/geometry.ts'
import { inView, onPage } from '../src/marks.ts'

function nearly(left, right) {
  for (const key of Object.keys(left)) assert.ok(Math.abs(left[key] - right[key]) < 1e-8, key + ' mismatch')
}

test('All source and edit rotations keep crop and marks aligned with the same source points', () => {
  const crop = { x: 0.15, y: 0.22, width: 0.7, height: 0.68 }
  for (const intrinsic of range(0, 3))
    for (const edit of range(0, 3)) {
      const f = frame({ turns: intrinsic, width: 1360, height: 971 }, { turns: edit, crop })
      nearly(inView(crop, f), { x: 0, y: 0, width: f.width, height: f.height })
      const mark = { x: 0.25, y: 0.35, width: 0.29, height: 0.18 }
      nearly(onPage(inView(mark, f), f), mark)
      for (const i of range(0, 16)) {
        const point = { x: (f.width * i) / 16, y: (f.height * (16 - i)) / 16 }
        nearly(toView(toPage(point, f), f), point)
      }
    }
})
test('Selecting a range from bottom to top returns ascending indices', () => {
  assert.deepEqual(range(6, 3), [3, 4, 5, 6])
  assert.deepEqual(range(3, 3), [3])
})
