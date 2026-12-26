import { useEffect, useState } from 'react'
import { annotationsAt, destination, type Asset } from './documents'
import { rectBy, toView, type Page, type Rect } from './geometry'
import type { Workspace } from './workspace'

interface Link {
  rect: Rect
  offset: number
}
export async function internalLinks(a: Asset, offset: number) {
  const links: Link[] = []
  const annotations = await annotationsAt(a, offset)
  const page = await a.pdf!.getPage(offset + 1)
  const [left, bottom, right, top] = page.view
  for (const note of annotations) {
    // Do not follow remote URLs, file references, launch actions or scripts.
    if (
      note.subtype !== 'Link' ||
      !note.dest ||
      note.url ||
      note.unsafeUrl ||
      note.action ||
      note.actions ||
      note.noView ||
      note.hidden
    )
      continue
    if (!Array.isArray(note.rect) || !note.rect.every(Number.isFinite)) continue
    const [x, y, u, v] = note.rect
    if (!(u > x && v > y)) continue
    const pageNumber = await destination(a.pdf!, note.dest)
    if (pageNumber === undefined) continue
    links.push({
      offset: pageNumber,
      rect: {
        x: (x - left) / (right - left),
        y: (y - bottom) / (top - bottom),
        width: (u - x) / (right - left),
        height: (v - y) / (top - bottom),
      },
    })
    if (links.length === 1024) break
  }
  return links
}
export function PageLinks({ m, a, p, width }: { m: Workspace; a: Asset; p: Page; width: number }) {
  const [links, set] = useState<Link[]>([])
  useEffect(() => {
    let live = true
    void internalLinks(a, p.offset)
      .then((data) => {
        if (live) set(data)
      })
      .catch(() => {})
    return () => {
      live = false
    }
  }, [a, p.offset])
  const f = m.frame(p),
    scale = width / f.width
  if (!links.length) return null
  const targets = new Map<number, number>()
  m.pages.forEach((item, i) => {
    if (item.source === p.source && !targets.has(item.offset)) targets.set(item.offset, i)
  })
  return links.map((link, i) => {
    const target = targets.get(link.offset)
    if (target === undefined) return null
    const r = rectBy(link.rect, (q) => toView(q, f))
    if (r.x + r.width <= 0 || r.y + r.height <= 0 || r.x >= f.width || r.y >= f.height) return null
    const label = '前往第 ' + (target + 1) + ' 页'
    return (
      <button
        type="button"
        className="page-link"
        key={i}
        title={label}
        aria-label={label}
        style={{ left: r.x * scale, top: r.y * scale, width: r.width * scale, height: r.height * scale }}
        onClick={() => m.go(target)}
      />
    )
  })
}
