import { memo, useEffect, useRef, useState } from 'react'
import { TextLayer } from 'pdfjs-dist'
import { canvasSize, renderTo, textAt, type Asset, type PageText } from './documents'
import { clamp, frame, rectBy, toPage, type Page, type Rect } from './geometry'
import { type Hit, type Workspace } from './workspace'
import { Loupe } from './Loupe'
import { PageLinks } from './PageLinks'
import { Fields } from './Fields'
import { Drawing } from './Drawing'

export const Raster = memo(function Raster({
  asset,
  page,
  width,
  height,
  small = false,
}: {
  asset: Asset
  page: Page
  width: number
  height: number
  small?: boolean
  revision?: number
}) {
  const host = useRef<HTMLDivElement>(null)
  const [failed, fail] = useState(false)
  useEffect(() => {
    const node = host.current!
    return () => {
      const last = node.querySelector('canvas')
      if (last) last.width = 0
    }
  }, [])
  const key = JSON.stringify([
    page.offset,
    page.turns,
    page.crop,
    asset.image && page.layer.style,
    asset.sizes[page.offset],
  ])
  useEffect(() => {
    const node = host.current!
    const task = new AbortController()
    const ratio = small ? Math.max(1.5, Math.min(devicePixelRatio, 2)) : Math.max(1, devicePixelRatio)
    const { w, h } = canvasSize(width * ratio, height * ratio, small ? 512000 : 16_000_000)
    const canvas = document.createElement('canvas')
    canvas.width = w
    canvas.height = h
    canvas.setAttribute('aria-hidden', 'true')
    fail(false)
    void renderTo(canvas, asset, page, task.signal)
      .then(() => {
        if (!task.signal.aborted) {
          const old = node.querySelector('canvas')
          node.replaceChildren(canvas)
          node.dataset.rendered = 'true'
          if (old) old.width = 0
        } else canvas.width = 0
      })
      .catch((e) => {
        canvas.width = 0
        if (!task.signal.aborted) {
          node.replaceChildren()
          fail(true)
          console.warn('Page render failed', e.name)
        }
      })
    return () => {
      task.abort()
    }
  }, [asset, key, width, height, small])
  return (
    <>
      <div ref={host} className="raster" />
      {failed && (
        <span className="paper-error" role="alert">
          无法显示这一页
        </span>
      )}
    </>
  )
})
const emptyHits: Hit[] = []
function CopyLayer({
  model: m,
  asset,
  page,
  index,
  width,
  hits,
  active,
  position,
}: {
  model: Workspace
  asset: Asset
  page: Page
  index: number
  width: number
  hits: Hit[]
  active?: Hit
  position: number
}) {
  const ref = useRef<HTMLDivElement>(null)
  const [ready, setReady] = useState<{ layer: TextLayer; text: PageText } | null>(null)
  const f = frame(asset.sizes[page.offset], page)
  const scale = width / f.width
  const [rects, setRects] = useState<{ current: boolean; rect: Rect }[]>([])
  useEffect(() => {
    let stopped = false
    let layer: TextLayer | undefined
    const parent = ref.current!
    const container = document.createElement('div')
    container.className = 'text-layer'
    setReady(null)
    const work = async () => {
      const [pdfPage, text] = await Promise.all([
        asset.pdf!.getPage(page.offset + 1),
        textAt(asset, page.offset),
      ])
      if (stopped) return
      const viewport = pdfPage.getViewport({ scale, rotation: 0 })
      container.style.setProperty('--total-scale-factor', String(scale * pdfPage.userUnit))
      parent.replaceChildren(container)
      layer = new TextLayer({ container, viewport, textContentSource: text.content })
      await layer.render()
      if (!stopped) setReady({ layer, text })
    }
    void work().catch(() => {})
    return () => {
      stopped = true
      layer?.cancel()
      container.remove()
    }
  }, [asset, page.offset, scale])
  useEffect(() => {
    if (!ready || hits.length === 0) {
      setRects([])
      return
    }
    const parent = ref.current!.parentElement!,
      base = parent.getBoundingClientRect()
    const { text, layer } = ready
    const boxes: { current: boolean; rect: Rect }[] = []
    const list = hits.filter((h) => h.index === index)
    for (const hit of list) {
      let low = 0,
        high = text.offsets.length
      while (low < high) {
        const mid = (low + high) >> 1
        if (text.offsets[mid] <= hit.start) low = mid + 1
        else high = mid
      }
      for (let j = Math.max(0, low - 1); j < text.offsets.length && text.offsets[j] < hit.end; j++) {
        const div = layer.textDivs[j],
          node = div?.firstChild
        if (!node || node.nodeType !== Node.TEXT_NODE || !div.isConnected) continue
        const start = text.offsets[j],
          range = document.createRange()
        const a = clamp(hit.start - start, 0, node.textContent!.length),
          b = clamp(hit.end - start, 0, node.textContent!.length)
        if (a >= b) continue
        range.setStart(node, a)
        range.setEnd(node, b)
        const box = range.getBoundingClientRect()
        boxes.push({
          current: hit === active,
          rect: { x: box.x - base.x, y: box.y - base.y, width: box.width, height: box.height },
        })
      }
    }
    setRects(boxes)
    const selected = boxes.find((b) => b.current)
    if (selected) {
      const viewport = parent.closest('.viewport')
      if (viewport) {
        const r = viewport.getBoundingClientRect(),
          b = selected.rect,
          y = base.top + b.y - r.top
        const header = parent.closest('.content')?.querySelector('.topbar')?.clientHeight ?? 0
        if (y < header || y + b.height > r.height) viewport.scrollTop += y - (r.height + header) / 2
        const x = base.left + b.x - r.left
        if (x < 0 || x + b.width > r.width) viewport.scrollLeft += x - r.width / 2
      }
    }
  }, [ready, index, hits, active, position, page, width])
  const translations = [
    '',
    `translateX(${f.w * scale}px)`,
    'translate(100%,100%)',
    `translateY(${f.h * scale}px)`,
  ]
  function capture() {
    const selection = window.getSelection()
    if (!selection?.rangeCount || selection.isCollapsed || !selection.toString().trim()) {
      m.pick = undefined
      return
    }
    const element = ref.current
    if (!element || !element.contains(selection.anchorNode) || !element.contains(selection.focusNode)) return
    const pageBox = element.parentElement!.getBoundingClientRect()
    const rects = Array.from(selection.getRangeAt(0).getClientRects())
      .filter((r) => r.width > 0 && r.height > 0)
      .map((r) =>
        rectBy(
          {
            x: (r.x - pageBox.x) / scale,
            y: (r.y - pageBox.y) / scale,
            width: r.width / scale,
            height: r.height / scale,
          },
          (q) => toPage(q, f),
        ),
      )
      .filter((r) => r.width > 0 && r.height > 0)
    m.pick = { index, rects }
    if (m.highlightOn && rects.length) m.highlightText()
  }
  return (
    <>
      {rects.map(({ rect: r, current }, i) => (
        <span
          key={i}
          className={'found' + (current ? ' current' : '')}
          style={{ left: r.x, top: r.y, width: r.width, height: r.height }}
        />
      ))}
      <div
        ref={ref}
        className={'copy-layer' + (asset.canCopy ? '' : ' no-copy')}
        onMouseUp={capture}
        onKeyUp={capture}
        style={{
          width: (f.turns % 2 ? f.h : f.w) * scale,
          height: (f.turns % 2 ? f.w : f.h) * scale,
          left: -f.x * scale,
          top: -f.y * scale,
          transform: translations[f.turns] + ' rotate(' + f.turns * 90 + 'deg)',
        }}
      />
    </>
  )
}

interface Props {
  m: Workspace
  page: Page
  asset: Asset
  index: number
  width: number
  height: number
  small?: boolean
}
export function Surface({ m, page, asset, index, width, height, small = false }: Props) {
  return (
    <div className="surface" style={{ width, height }}>
      <Raster
        asset={asset}
        revision={m.geometryVersion}
        page={
          m.settingsDraft && m.index === index
            ? { ...page, layer: { ...page.layer, style: m.settingsDraft } }
            : page
        }
        width={width}
        height={height}
        small={small}
      />
      {!small && !m.presenting && asset.pdf && (
        <CopyLayer
          model={m}
          asset={asset}
          page={page}
          index={index}
          width={width}
          hits={m.searchOpen ? m.results : emptyHits}
          active={m.results[m.hit]}
          position={m.revealHit}
        />
      )}
      {!small && asset.pdf && !m.presenting && m.tool === 'select' && !m.highlightOn && !m.loupe && (
        <PageLinks m={m} a={asset} p={page} width={width} />
      )}
      {asset.form && <Fields m={m} index={index} width={width} small={small || m.presenting} />}
      <Drawing m={m} index={index} page={page} small={small || m.presenting} />
      {!small && m.loupe && <Loupe m={m} p={page} />}
    </div>
  )
}
