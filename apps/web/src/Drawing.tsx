import { useRef, useState, type PointerEvent } from 'react'
import {
  box,
  clamp,
  hex,
  type Mark,
  type Page,
  type Point,
  type Rect,
  type Frame,
  type Kind,
} from './geometry'
import {
  createMark,
  distance,
  family,
  fitIn,
  inView,
  isText,
  lines,
  moveTo,
  pointsBox,
  shapes,
} from './marks'
import type { Workspace, Tool } from './workspace'
import { context } from './Menu'

function Label({ mark, f }: { mark: Mark; f: Frame }) {
  const { weight, italic, align, x, y, step, visible, rect: r } = lines(mark, f)
  return (
    <svg x={r.x} y={r.y} width={r.width} height={r.height} overflow="hidden">
      <text
        fontFamily={family}
        fontSize={mark.size}
        fontWeight={weight}
        fontStyle={italic}
        textAnchor={align === 1 ? 'middle' : align === 2 ? 'end' : 'start'}
        fill={hex(mark.color)}
      >
        {visible.map((s, i) => (
          <tspan x={x - r.x} y={y - r.y + i * step} key={i}>
            {s}
          </tspan>
        ))}
      </text>
    </svg>
  )
}
function Shape({ mark, f }: { mark: Mark; f: Frame }) {
  return (
    <>
      {shapes(mark, f).map((part, i) => (
        <path
          key={i}
          d={part.d}
          fill={part.fill || 'none'}
          stroke={part.stroke || 'none'}
          strokeWidth={part.weight}
          strokeLinecap="round"
          strokeLinejoin="round"
          opacity={part.opacity}
        />
      ))}
      {isText(mark.kind) && <Label mark={mark} f={f} />}
    </>
  )
}
interface Gesture {
  first: Point
  points: Point[]
  tool: Tool
  position: number
  resize: boolean
  before?: Mark
}
interface Preview {
  item?: Mark
  area?: Rect
  index: number
}
function shifted(mark: Mark, x: number, y: number, f: Frame) {
  const b = inView(mark.bounds, f)
  return moveTo(mark, { ...b, x: b.x + x, y: b.y + y }, f)
}
export function nudge(m: Workspace, x: number, y: number) {
  if (m.mark) m.replace(shifted(m.mark, x, y, m.frame(m.active)))
  else if (m.area) {
    m.area = fitIn({ ...m.area, x: m.area.x + x, y: m.area.y + y }, m.frame(m.active))
    m.notify()
  }
}
function proposal(d: Gesture, q: Point, m: Workspace, f: Frame): Preview {
  const base = d.first,
    index = d.position,
    dx = q.x - base.x,
    dy = q.y - base.y
  if (d.before) {
    const r = inView(d.before.bounds, f)
    const size = {
      ...r,
      width: clamp(r.width + dx, 2, f.width - r.x),
      height: clamp(r.height + dy, 2, f.height - r.y),
    }
    const item = d.resize ? moveTo(d.before, size, f) : shifted(d.before, dx, dy, f)
    return { item, index }
  }
  if (d.tool === 'area') return { area: box(base, q), index }
  const tap = distance(base, q) < 2
  let kind: Kind = d.tool === 'sketch' ? 'ink' : (d.tool as Kind)
  const scale = m.image ? clamp(1 / m.actualScale, 1, 20) : 1
  const size = clamp(m.size * scale, 4, 512)
  const width = isText(kind) ? size * 10 : f.width * 0.22,
    height = isText(kind) ? size * (kind === 'note' ? 6 : 2) : width * 0.65
  let b = tap ? fitIn({ x: base.x - width / 2, y: base.y - height / 2, width, height }, f) : box(base, q)
  let points: Point[] = []
  if (kind === 'line' || kind === 'arrow') {
    points = tap
      ? [
          { x: b.x, y: b.y + b.height },
          { x: b.x + b.width, y: b.y },
        ]
      : [base, q]
  } else if (kind === 'ink' || kind === 'signature') {
    points = d.points.length > 1 ? d.points : [base, q]
    b = pointsBox(points, f)
    if (d.tool === 'sketch' && points.length > 5) {
      const length = points.reduce((s, p, i) => (i ? s + distance(points[i - 1], p) : 0), 0)
      if (length > 4 && distance(base, q) > length * 0.94) {
        kind = 'line'
        points = [base, q]
      } else if (distance(base, q) < length * 0.12 && b.width > 10 && b.height > 10) {
        const corners = points.filter(
          (p) =>
            Math.abs(p.x - b.x - b.width / 2) > 0.39 * b.width &&
            Math.abs(p.y - b.y - b.height / 2) > 0.39 * b.height,
        )
        kind = corners.length / points.length > 0.12 ? 'rectangle' : 'ellipse'
        points = []
      }
    }
  }
  return {
    index,
    item: createMark(kind, b, points, f, {
      weight: clamp(m.weight * scale, 0.1, 128),
      size,
      stroke: m.stroke,
      fill: m.fill,
      traits: m.traits,
    }),
  }
}

export function Drawing({
  m,
  index,
  page,
  small,
}: {
  m: Workspace
  index: number
  page: Page
  small: boolean
}) {
  const ref = useRef<SVGSVGElement>(null)
  const draw = useRef<Gesture | null>(null)
  const [preview, show] = useState<Preview>()
  const f = m.frame(page),
    editable = !small && m.canEdit
  const chosen = editable && m.index === index ? m.selectedMark : -1
  const canDraw = editable && m.tool !== 'select' && m.tool !== 'pointer'
  const selected = preview?.item ?? page.layer.marks[chosen]
  const area = preview?.area ?? (m.index === index && !small ? m.area : undefined)
  const r = clamp(4 / m.actualScale, 0.15, 1000)
  const actual = selected ? inView(selected.bounds, f) : undefined
  const margin = selected ? r * 0.85 + selected.weight / 2 : 0
  const bounds =
    area ??
    (actual
      ? {
          x: actual.x - margin,
          y: actual.y - margin,
          width: actual.width + 2 * margin,
          height: actual.height + 2 * margin,
        }
      : null)
  function locate(e: PointerEvent): Point {
    const b = ref.current!.getBoundingClientRect()
    return {
      x: clamp((e.clientX - b.x) / b.width) * f.width,
      y: clamp((e.clientY - b.y) / b.height) * f.height,
    }
  }
  function begin(e: PointerEvent, position = -1, resize = false) {
    if (!editable || e.button !== 0 || !e.isPrimary || draw.current) return
    if (canDraw) position = -1
    if (!canDraw && position < 0) {
      m.selectMark(-1)
      m.use('select')
      return
    }
    e.preventDefault()
    e.stopPropagation()
    if (m.index !== index) m.onScroll(index)
    if (position >= 0) m.selectMark(position)
    const first = locate(e)
    ref.current!.setPointerCapture(e.pointerId)
    draw.current = {
      first,
      tool: m.tool,
      points: [first],
      position,
      resize,
      before: page.layer.marks[position],
    }
  }
  function update(e: PointerEvent) {
    const d = draw.current
    if (!d || !e.isPrimary) return
    const q = locate(e)
    if (
      (d.tool === 'sketch' || d.tool === 'ink' || d.tool === 'signature') &&
      d.points.length < 16384 &&
      distance(d.points.at(-1)!, q) * m.actualScale > 0.75
    )
      d.points.push(q)
    show(proposal(d, q, m, f))
  }
  function end(e: PointerEvent) {
    const d = draw.current
    if (!d || !e.isPrimary) return
    draw.current = null
    show(undefined)
    const q = locate(e),
      length = distance(d.first, q) * m.actualScale
    if (d.before && length < 0.5) return
    if (
      (d.tool === 'ink' || d.tool === 'sketch' || d.tool === 'signature') &&
      d.points.length <= 1 &&
      length < 1
    )
      return
    const { item, area } = proposal(d, q, m, f)
    if (area) {
      m.area = area.width > 0.01 && area.height > 0.01 ? area : undefined
      m.notify()
      return
    }
    if (!item) return
    if (d.before) m.replace(item)
    else if (isText(item.kind)) m.editText(index, item)
    else m.add(index, item)
  }
  return (
    <svg
      ref={ref}
      viewBox={`0 0 ${f.width} ${f.height}`}
      className={
        'drawing' + (canDraw ? ' drawing-on' : '') + (editable && m.tool === 'pointer' ? ' pointing' : '')
      }
      onPointerDown={(e) => begin(e)}
      onPointerMove={update}
      onPointerUp={end}
      onPointerCancel={() => {
        draw.current = null
        show(undefined)
      }}
      aria-hidden="true"
    >
      {page.layer.marks.map((mark, i) => (
        <g
          key={i}
          className={editable && !canDraw ? 'drawn' : ''}
          onPointerDown={(e) => begin(e, i)}
          onDoubleClick={(e) => {
            if (editable && !canDraw && isText(mark.kind)) {
              e.stopPropagation()
              m.editText(index, mark, i)
            }
          }}
          onContextMenu={(e) => {
            if (!editable) return
            if (index !== m.index) m.onScroll(index)
            m.selectMark(i)
            context(e, [
              isText(mark.kind) ? { label: '编辑文字…', run: () => m.editText(index, mark, i) } : null,
              { label: '创建副本', run: () => m.add(index, shifted(mark, 12, 12, f)) },
              { label: '删除标记', danger: true, run: () => m.deleteMark() },
            ])
          }}
        >
          {mark.text && <title>{mark.text}</title>}
          <Shape mark={preview?.index === i && preview.item ? preview.item : mark} f={f} />
        </g>
      ))}
      {preview?.index === -1 && preview.item && <Shape mark={preview.item} f={f} />}
      {bounds && editable && (
        <>
          <rect
            {...bounds}
            fill={area ? 'rgba(35,132,255,.11)' : 'none'}
            stroke="white"
            strokeWidth={r * 0.6}
            pointerEvents="none"
          />
          <rect
            {...bounds}
            fill="none"
            stroke="#007aff"
            strokeWidth={r * 0.32}
            strokeDasharray={area ? `${r} ${r}` : undefined}
            pointerEvents="none"
          />
          {chosen >= 0 && (
            <circle
              className="handle"
              cx={bounds.x + bounds.width}
              cy={bounds.y + bounds.height}
              r={r * 1.25}
              strokeWidth={r * 0.4}
              fill="#087dfb"
              stroke="white"
              onPointerDown={(e) => begin(e, chosen, true)}
            />
          )}
        </>
      )}
    </svg>
  )
}
