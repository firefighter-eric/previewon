import { useLayoutEffect, useMemo, useRef, useState, type RefObject } from 'react'
import { Surface } from './Surface'
import { clamp } from './geometry'
import { type Workspace } from './workspace'
import { usePageDrag } from './pageDrag'
import { context } from './Menu'
import { pageMenu, zoomOptions } from './Toolbar'

export function useSize(ref: RefObject<HTMLElement | null>) {
  const [size, setSize] = useState({ width: 0, height: 0 })
  useLayoutEffect(() => {
    const element = ref.current!
    const update = () => setSize({ width: element.clientWidth, height: element.clientHeight })
    const observer = new ResizeObserver(update)
    observer.observe(element)
    update()
    return () => observer.disconnect()
  }, [ref])
  return size
}

export function useScroll(ref: RefObject<HTMLElement | null>) {
  const [y, setY] = useState(0)
  useLayoutEffect(() => {
    let id = 0
    const node = ref.current!
    const update = () => {
      if (!id)
        id = requestAnimationFrame(() => {
          id = 0
          setY(node.scrollTop)
        })
    }
    node.addEventListener('scroll', update, { passive: true })
    update()
    return () => {
      cancelAnimationFrame(id)
      node.removeEventListener('scroll', update)
    }
  }, [ref])
  return y
}
interface Tile {
  x: number
  y: number
  w: number
  h: number
  index: number
  scale: number
}
export function visible<T extends { y: number; h: number }>(rows: T[], y: number, h: number, pad = 0) {
  let a = 0,
    b = rows.length
  while (a < b) {
    const mid = (a + b) >> 1
    if (rows[mid].y + rows[mid].h < y - pad) a = mid + 1
    else b = mid
  }
  let end = a
  while (end < rows.length && rows[end].y <= y + h + pad) end++
  return rows.slice(a, end)
}
function arrange(m: Workspace, width: number, height: number) {
  const gap = m.narrow ? 12 : 10,
    px = m.narrow ? 5 : 13,
    py = m.narrow ? 11 : 7
  const grid = m.sidebar === 'grid',
    pair = m.layout === 'pair',
    stream = m.layout === 'continuous'
  const count = m.pages.length,
    tiles: Tile[] = []
  let totalW = width,
    totalH = height
  if (grid) {
    const columns = Math.max(1, Math.floor(width / 180)),
      cell = width / columns
    for (let i = 0; i < count; i++) {
      const f = m.frame(m.pages[i]),
        scale = Math.min((cell - 34) / f.width, 154 / f.height),
        w = f.width * scale,
        h = f.height * scale
      tiles.push({
        index: i,
        x: cell * (i % columns) + (cell - w) / 2,
        y: Math.floor(i / columns) * 212 + 18 + (154 - h) / 2,
        w,
        h,
        scale,
      })
    }
    return { tiles, w: width, h: Math.max(height, Math.ceil(count / columns) * 212) }
  }
  const start = stream ? 0 : pair ? m.index - (m.index % 2) : m.index
  const end = stream ? count : Math.min(count, start + (pair ? 2 : 1))
  const frames = m.pages.slice(start, end).map((p) => m.frame(p))
  let widest = 0,
    tallest = 0
  for (const f of frames) {
    widest = pair ? widest + f.width : Math.max(widest, f.width)
    tallest = Math.max(tallest, f.height)
  }
  const spread = pair && frames.length === 2 ? 4 : 0
  const fitW = (width - 2 * px - spread) / widest
  const fitH = (height - 2 * py) / tallest
  const zoom = Math.max(
    0.0001,
    typeof m.zoom === 'number'
      ? m.zoom
      : m.zoom === 'auto'
        ? Math.min(1, fitW, fitH)
        : m.zoom === 'fit'
          ? Math.min(fitW, fitH)
          : fitW,
  )
  const used = widest * zoom + spread
  totalW = Math.max(totalW, used + px * 2)
  let x = (totalW - used) / 2,
    y = py
  if (!stream || count === 1) totalH = Math.max(height, tallest * zoom + py * 2)
  frames.forEach((f, n) => {
    const w = f.width * zoom,
      h = f.height * zoom
    tiles.push({
      index: start + n,
      x: pair ? x : (totalW - w) / 2,
      y: stream && count !== 1 ? y : (totalH - h) / 2,
      w,
      h,
      scale: zoom,
    })
    if (stream) y += h + gap
    if (pair) x += w + spread
  })
  if (stream && count !== 1) totalH = Math.max(height, y - gap + py)
  return { tiles, w: totalW, h: totalH }
}

export function Viewer({ m }: { m: Workspace }) {
  const ref = useRef<HTMLDivElement>(null)
  const { width, height: outerHeight } = useSize(ref)
  const offset = useScroll(ref)
  const suppress = useRef(false)
  const grouped = m.sidebar === 'grid'
  const drag = usePageDrag(m)
  const inset = grouped ? 0 : m.markup ? (m.narrow ? 92 : 88) : 52
  const height = Math.max(0, outerHeight - inset)
  const current = m.layout === 'continuous' || grouped ? -1 : m.index
  const layout = useMemo(
    () => arrange(m, Math.max(40, width), Math.max(40, height)),
    [m, m.pages, m.geometryVersion, m.layout, m.zoom, m.narrow, width, height, current, grouped],
  )
  const all = layout.tiles
  const target = all[grouped || m.layout === 'continuous' ? m.index : m.index - all[0].index]
  const old = useRef<
    { serial: number; height: number; width: number; index: number; x: number; y: number } | undefined
  >(undefined)
  useLayoutEffect(() => {
    const el = ref.current
    if (!el || !width || !height || !target) return
    suppress.current = true
    m.actualScale = target.scale
    m.viewSize = { width, height }
    const prev = old.current
    const region = m.command.region
    if (region && prev?.serial !== m.command.serial && !grouped) {
      el.scrollTop = target.y + (region.y + region.height / 2) * target.scale - height / 2
      el.scrollLeft = target.x + (region.x + region.width / 2) * target.scale - width / 2
    } else if (
      (m.command.center || prev?.serial === m.command.serial) &&
      prev &&
      prev.index === target.index &&
      !grouped &&
      !(prev.serial === m.command.serial && el.scrollTop <= 1)
    ) {
      el.scrollTop = target.y + ((el.scrollTop + height / 2 - prev.y) * target.h) / prev.height - height / 2
      el.scrollLeft = target.x + ((el.scrollLeft + width / 2 - prev.x) * target.w) / prev.width - width / 2
    } else {
      el.scrollTop = grouped ? Math.max(0, target.y - 32) : target.y - (m.narrow ? 11 : 7)
      if (m.layout === 'pair' && !grouped) el.scrollTop = 0
      el.scrollLeft = (layout.w - width) / 2
    }
    old.current = {
      serial: m.command.serial,
      height: target.h,
      width: target.w,
      index: target.index,
      x: target.x,
      y: target.y,
    }
    const id = requestAnimationFrame(() => {
      suppress.current = false
    })
    return () => cancelAnimationFrame(id)
  }, [m, m.command.serial, width, height, current, grouped, m.geometryVersion])
  useLayoutEffect(() => {
    const el = ref.current!
    const onScroll = () => {
      if (suppress.current || grouped || m.layout !== 'continuous' || !height) return
      const y = el.scrollTop
      const rows = visible(all, y, height)
      if (!rows.length) return
      // When several full pages fit, a programmatic jump can only scroll
      // as far as the bottom. Keep that target while it is fully visible.
      const active = all[m.index]
      if (active?.h < height * 0.62 && active.y >= y && active.y + active.h <= y + height) return
      const probe = y + height * 0.38
      const next = rows.find((t) => t.y + t.h >= probe) ?? rows.at(-1)!
      if (next && next.index !== m.index) {
        m.onScroll(next.index)
        old.current = {
          serial: m.command.serial,
          height: next.h,
          width: next.w,
          index: next.index,
          x: next.x,
          y: next.y,
        }
      }
    }
    const zoom = (e: WheelEvent) => {
      if (!e.ctrlKey && !e.metaKey) return
      e.preventDefault()
      if (!grouped) m.zoomBy(Math.exp(-clamp(e.deltaY, -80, 80) * 0.007))
    }
    el.addEventListener('wheel', zoom, { passive: false })
    el.addEventListener('scroll', onScroll, { passive: true })
    return () => {
      el.removeEventListener('wheel', zoom)
      el.removeEventListener('scroll', onScroll)
    }
  }, [m, all, height, grouped])
  const views = visible(all, offset, height, grouped ? 420 : height * 0.45)
  return (
    <main
      ref={ref}
      className={'viewport ' + (grouped ? 'overview' : '') + (m.image ? ' photo' : '')}
      aria-label="文档"
      tabIndex={0}
      onContextMenu={(e) => {
        if (!window.getSelection()?.toString())
          context(e, [...zoomOptions(m).slice(0, 4), null, ...pageMenu(m)])
      }}
    >
      {width > 0 && (
        <div className="sheets" style={{ width: layout.w, height: layout.h }}>
          {views.map((t) => {
            const i = t.index,
              p = m.pages[i],
              active = m.indices.includes(i)
            return (
              <div
                className={
                  'sheet' +
                  (grouped && active ? ' selected' : '') +
                  (grouped && i === drag.target ? ' drop' : '')
                }
                {...(grouped ? drag.events(i) : {})}
                data-page={i + 1}
                key={p.id}
                style={{ top: t.y, left: t.x, width: t.w, height: t.h }}
                role={grouped ? 'button' : 'region'}
                tabIndex={grouped && i === m.index ? 0 : undefined}
                aria-pressed={grouped ? active : undefined}
                aria-label={'第 ' + (i + 1) + ' 页'}
                onMouseDown={() => {
                  if (!grouped && i !== m.index) m.onScroll(i)
                }}
                onClick={(e) => {
                  if (grouped) {
                    m.select(i, e.shiftKey, e.metaKey || e.ctrlKey)
                    e.currentTarget.focus({ preventScroll: true })
                  }
                }}
                onDoubleClick={() => {
                  if (grouped) m.go(i)
                }}
                onContextMenu={(e) => {
                  if (grouped) {
                    if (!active) m.select(i)
                    context(e, pageMenu(m))
                  }
                }}
              >
                <Surface
                  m={m}
                  page={p}
                  asset={m.asset(p)}
                  index={i}
                  width={t.w}
                  height={t.h}
                  small={grouped}
                />
                {grouped && <span>{i + 1}</span>}
              </div>
            )
          })}
        </div>
      )}
    </main>
  )
}
