import type { Page, Point, Rect } from '../../../bindings/wasm/kernel.ts'
export * from '../../../bindings/wasm/kernel.ts'
export interface Metrics {
  width: number
  height: number
  turns: number
  box: [number, number, number, number]
  unit: number
}
export const clamp = (v: number, min = 0, max = 1) => Math.max(min, Math.min(max, v))
export function transform({ x, y }: Point, t: number): Point {
  switch ((t + 4) % 4) {
    case 1:
      return { x: y, y: x }
    case 2:
      return { x: 1 - x, y }
    case 3:
      return { x: 1 - y, y: 1 - x }
    default:
      return { x, y: 1 - y }
  }
}
export function box(a: Point, b: Point): Rect {
  return {
    x: Math.min(a.x, b.x),
    y: Math.min(a.y, b.y),
    width: Math.abs(a.x - b.x),
    height: Math.abs(a.y - b.y),
  }
}
export const corners = (r: Rect): [Point, Point] => [
  { x: r.x, y: r.y },
  { x: r.x + r.width, y: r.y + r.height },
]
export function rectBy(r: Rect, fn: (p: Point) => Point): Rect {
  const [a, b] = corners(r)
  return box(fn(a), fn(b))
}
export function frame(m: Metrics, p: Page) {
  const turns = (m.turns + p.turns) % 4
  const rect = rectBy(p.crop, (q) => transform(q, turns))
  const w = turns % 2 ? m.height : m.width,
    h = turns % 2 ? m.width : m.height
  return { turns, w, h, x: w * rect.x, y: h * rect.y, width: rect.width * w, height: rect.height * h }
}
export type Frame = ReturnType<typeof frame>
export function toPage(q: Point, f: Frame) {
  return transform({ x: clamp((q.x + f.x) / f.w), y: clamp((q.y + f.y) / f.h) }, f.turns)
}
export function toView(q: Point, f: Frame) {
  const t = transform(q, f.turns)
  return { x: t.x * f.w - f.x, y: t.y * f.h - f.y }
}
export function union(a: Rect, b: Rect): Rect {
  const x = Math.min(a.x, b.x),
    y = Math.min(a.y, b.y)
  return {
    x,
    y,
    width: Math.max(a.x + a.width, b.x + b.width) - x,
    height: Math.max(a.y + a.height, b.y + b.height) - y,
  }
}
export function hex(n: number) {
  return '#' + (n & 0xffffff).toString(16).padStart(6, '0')
}
export function fileSize(n: number) {
  if (n < 1024) return n + ' B'
  if (n < 1024 ** 2) return (n / 1024).toFixed(1) + ' KB'
  return (n / 1024 ** 2).toFixed(1) + ' MB'
}
export function filename(name: string) {
  return name.replace(/\.[a-z0-9]{1,8}$/i, '')
}
export function range(start: number, end: number) {
  const first = Math.min(start, end)
  return Array.from({ length: Math.abs(start - end) + 1 }, (_, i) => first + i)
}
