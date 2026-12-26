import {
  strokes,
  box,
  clamp,
  hex,
  rectBy,
  toPage,
  toView,
  union,
  type Frame,
  type Mark,
  type Rect,
  type Point,
  type Kind,
} from './geometry.ts'

export const isText = (k: Kind) => k === 'text' || k === 'note'
export const path = (points: Point[]) => points.map(({ x, y }, i) => (i ? 'L' : 'M') + x + ' ' + y).join(' ')
export const distance = (a: Point, b: Point) => Math.hypot(a.x - b.x, a.y - b.y)
export const inView = (r: Rect, f: Frame) => rectBy(r, (q) => toView(q, f))
export const onPage = (r: Rect, f: Frame) => rectBy(r, (q) => toPage(q, f))
export const fitIn = (r: Rect, f: Frame): Rect => {
  const width = clamp(r.width, Math.min(f.width, 0.01), f.width),
    height = clamp(r.height, Math.min(f.height, 0.01), f.height)
  return { width, height, x: clamp(r.x, 0, f.width - width), y: clamp(r.y, 0, f.height - height) }
}
export function moveTo(mark: Mark, rect: Rect, f: Frame): Mark {
  const b = onPage(fitIn(rect, f), f),
    o = mark.bounds
  return {
    ...mark,
    bounds: b,
    points: mark.points.map((p) => ({
      x: clamp(b.x + ((p.x - o.x) * b.width) / o.width),
      y: clamp(b.y + ((p.y - o.y) * b.height) / o.height),
    })),
  }
}
export function regular(r: Rect, star = false) {
  const n = star ? 10 : 6
  return Array.from({ length: n }, (_, i) => {
    const rad = i * ((2 * Math.PI) / n) - (star ? Math.PI / 2 : 0),
      scale = star && i % 2 ? 0.44 : 1
    return {
      x: r.x + (r.width * (1 + Math.cos(rad) * scale)) / 2,
      y: r.y + (r.height * (1 + Math.sin(rad) * scale)) / 2,
    }
  })
}
export function pointsBox(points: Point[], f: Frame) {
  let r = box(points[0], points[0])
  for (const q of points) r = union(r, box(q, q))
  if (r.width < 0.01) r.width = 0.01
  if (r.height < 0.01) r.height = 0.01
  return fitIn(r, f)
}
export function createMark(
  kind: Kind,
  rect: Rect,
  points: Point[],
  f: Frame,
  style: { stroke: number; fill: number; weight: number; size: number; traits: number },
): Mark {
  const b = fitIn(rect, f)
  if (kind === 'polygon') points = regular(b)
  if (points.length) rect = pointsBox(points, f)
  const note = kind === 'note'
  return {
    kind,
    bounds: onPage(points.length ? rect : b, f),
    points: points.map((p) => toPage(p, f)),
    text: '',
    color: note ? 0x423607 : style.stroke,
    fill: note ? 0x1ffec88 : style.fill,
    weight: style.weight,
    size: style.size,
    traits: style.traits,
  }
}

export interface Primitive {
  d: string
  fill?: string
  stroke?: string
  weight?: number
  opacity?: number
}
function rectangle({ x, y, width: w, height: h }: Rect) {
  return `M${x} ${y}h${w}v${h}h${-w}Z`
}
export function shapes(mark: Mark, f: Frame): Primitive[] {
  const r = inView(mark.bounds, f)
  const { x, y, width: w, height: h } = r
  const color = hex(mark.color),
    fill = mark.fill ? hex(mark.fill) : undefined
  const { weight, kind } = mark
  switch (kind) {
    case 'signature':
      return strokes(mark).map((line) => ({ d: path(line.map((q) => toView(q, f))), stroke: color, weight }))
    case 'highlight':
      return [{ d: rectangle(r), fill: color, opacity: 0.42 }]
    case 'underline':
    case 'strikeOut': {
      const yy = y + (kind === 'underline' ? h : h * 0.55)
      return [{ d: `M${x} ${yy}h${w}`, stroke: color, weight }]
    }
    case 'rectangle':
      return [{ d: rectangle(r), stroke: color, fill, weight }]
    case 'ellipse':
      return [
        {
          d: `M${x} ${y + h / 2}a${w / 2} ${h / 2} 0 1 0 ${w} 0a${w / 2} ${h / 2} 0 1 0 ${-w} 0Z`,
          stroke: color,
          fill,
          weight,
        },
      ]
    case 'star':
      return [{ d: path(regular(r, true)) + 'Z', stroke: color, fill, weight }]
    case 'note':
    case 'text':
      return fill ? [{ d: rectangle(r), fill }] : []
    default: {
      const points = mark.points.map((q) => toView(q, f))
      const parts: Primitive[] = [
        {
          d: path(points) + (kind === 'polygon' ? 'Z' : ''),
          stroke: color,
          fill: kind === 'polygon' ? fill : undefined,
          weight,
        },
      ]
      if (kind === 'arrow') {
        const [a, b] = points
        const length = Math.min(distance(a, b) * 0.6, weight * 4.5 + 5)
        const angle = Math.atan2(a.y - b.y, a.x - b.x)
        const tip = (d: number) => ({
          x: b.x + Math.cos(angle + d) * length,
          y: b.y + Math.sin(angle + d) * length,
        })
        parts.push({ d: path([tip(0.48), b, tip(-0.48)]), stroke: color, weight })
      }
      return parts
    }
  }
}
export const family = '-apple-system, BlinkMacSystemFont, "PingFang SC", "Segoe UI", sans-serif'
let measure: CanvasRenderingContext2D | undefined
export function lines(mark: Mark, f: Frame) {
  const b = inView(mark.bounds, f)
  const { traits, size } = mark,
    pad = size * 0.2
  const weight = traits & 1 ? 650 : 400
  const italic = traits & 2 ? 'italic' : 'normal'
  const align = traits >> 2
  const x = b.x + (align === 1 ? b.width / 2 : align === 2 ? b.width - pad : pad)
  const font = `${italic} ${weight} ${size}px ${family}`
  const ctx = measure ?? (measure = document.createElement('canvas').getContext('2d')!)
  ctx.font = font
  const text: string[] = []
  const width = Math.max(1, b.width - pad * 2)
  for (const paragraph of mark.text.split('\n')) {
    let temp = '',
      used = 0
    for (const c of paragraph) {
      const n = ctx.measureText(c).width
      if (used + n > width && temp) {
        text.push(temp)
        temp = ''
        used = 0
      }
      temp += c
      used += n
    }
    text.push(temp)
  }
  const step = size * 1.24
  const count = Math.max(1, Math.floor((b.height - pad * 2) / step))
  const visible = text.slice(0, count)
  if (text.length > count) visible[count - 1] = visible[count - 1].slice(0, -1) + '…'
  return { font, weight, italic, align, x, y: b.y + size + pad, step, visible, rect: b }
}
export function paint(ctx: CanvasRenderingContext2D, m: Mark, f: Frame) {
  ctx.save()
  ctx.lineCap = 'round'
  ctx.lineJoin = 'round'
  for (const part of shapes(m, f)) {
    const geometry = new Path2D(part.d)
    ctx.globalAlpha = part.opacity ?? 1
    if (part.fill) {
      ctx.fillStyle = part.fill
      ctx.fill(geometry)
    }
    if (part.stroke) {
      ctx.lineWidth = part.weight!
      ctx.strokeStyle = part.stroke
      ctx.stroke(geometry)
    }
  }
  if (isText(m.kind)) {
    const { font, x, y, align, step, visible, rect: r } = lines(m, f)
    ctx.beginPath()
    ctx.rect(r.x, r.y, r.width, r.height)
    ctx.clip()
    ctx.fillStyle = hex(m.color)
    ctx.font = font
    ctx.textAlign = align === 1 ? 'center' : align === 2 ? 'right' : 'left'
    visible.forEach((s, i) => ctx.fillText(s, x, y + i * step))
  }
  ctx.restore()
}
