// Includes both host-to-Wasm copies. Does not include file IO or image decoding.
import { readFileSync } from 'node:fs'
import { performance } from 'node:perf_hooks'
import { Kernel, instantiate, neutral, adjustRGBA } from '../../../bindings/wasm/kernel.ts'
import { wasm } from '../tools/modules.mjs'

const api = await instantiate(readFileSync(wasm))
function measure(label, run, n) {
  const times = []
  for (let i = 0; i < n + 3; i++) {
    const work = run()
    const start = performance.now()
    work()
    const time = performance.now() - start
    if (i >= 3) times.push(time)
  }
  times.sort((a, b) => a - b)
  const p = (k) => times[Math.ceil(k * n) - 1].toFixed(2)
  console.log(label + ' (n=' + n + ') median ' + p(0.5) + ' ms, P95 ' + p(0.95) + ' ms')
}

const session = new Kernel(api, [{ id: 1, count: 1200 }])
try {
  session.snapshot()
  measure(
    '1,200 pages / rotate 5 + snapshot',
    () => () => {
      session.batch('right', [1, 11, 341, 791, 1062])
      session.snapshot()
    },
    100,
  )
} finally {
  session.dispose()
}

const w = 1920,
  h = 1080
const original = new Uint8ClampedArray(w * h * 4).fill(255)
for (let y = 260; y < 820; y++)
  for (let x = 600; x < 1320; x++) {
    const i = 4 * (y * w + x)
    original[i] = x % 241
    original[i + 1] = y % 251
    original[i + 2] = (x + y) % 201
  }
for (const [name, change] of [
  ['exposure + warmth', { exposure: -0.3, warmth: 0.15 }],
  ['color + saturation', { brightness: 0.1, saturation: 0.25 }],
  ['remove white border', { background: 22 }],
]) {
  const buffer = original.slice()
  measure(
    '1920x1080 / ' + name,
    () => {
      buffer.set(original)
      return () => adjustRGBA(api, buffer, w, h, { ...neutral, ...change })
    },
    20,
  )
}
