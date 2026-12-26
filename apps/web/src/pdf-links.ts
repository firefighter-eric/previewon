import {
  PDFArray,
  PDFDict,
  PDFHexString,
  PDFName,
  PDFNumber,
  PDFRef,
  PDFString,
  type PDFDocument,
  type PDFObject,
  type PDFPage,
} from 'pdf-lib'
import { destination, type Asset } from './documents'
import type { Page } from './geometry'
const key = PDFName.of

// copyPages follows object references. Detach page links in this temporary
// parser first, or a selected page can pull in the content of a removed page.
// Restore only retained internal destinations, using the new page objects.
export async function copyLinkedPages(dest: PDFDocument, source: PDFDocument, a: Asset, group: Page[]) {
  const offsets = new Map(source.getPages().map((p, i) => [p.ref.toString(), i]))
  const positions = new Map<number, number>()
  group.forEach((p, i) => {
    if (!positions.has(p.offset)) positions.set(p.offset, i)
  })
  async function target(d: PDFObject | undefined) {
    if (d instanceof PDFArray) {
      const ref = d.get(0)
      if (ref instanceof PDFNumber) return ref.asNumber()
      if (ref instanceof PDFRef) return offsets.get(ref.toString())
    } else if (d instanceof PDFName || d instanceof PDFString || d instanceof PDFHexString) {
      return destination(a.pdf!, d.decodeText())
    }
  }
  const links = new Map<number, { slot: number; to: number }[]>()
  for (const offset of positions.keys()) {
    const page = source.getPage(offset),
      annotations = page.node.Annots()
    if (!annotations) continue
    const kept = source.context.obj([])
    const pageLinks: { slot: number; to: number }[] = []
    for (let i = 0; i < annotations.size(); i++) {
      const annotation = annotations.lookup(i)
      if (!(annotation instanceof PDFDict)) continue
      annotation.delete(key('P'))
      if (annotation.lookup(key('Subtype')) === key('Link')) {
        const action = annotation.lookup(key('A'))
        const goTo = action instanceof PDFDict && action.lookup(key('S')) === key('GoTo')
        const d = goTo ? action.lookup(key('D')) : annotation.lookup(key('Dest'))
        if (d || goTo) {
          const index = await target(d)
          const to = index === undefined ? undefined : positions.get(index)
          if (to === undefined) continue
          annotation.delete(key('Dest'))
          annotation.delete(key('A'))
          pageLinks.push({ slot: kept.size(), to })
        }
      }
      kept.push(annotations.get(i))
    }
    if (kept.size()) page.node.set(key('Annots'), kept)
    else page.node.delete(key('Annots'))
    if (pageLinks.length) links.set(offset, pageLinks)
  }
  const batch: PDFPage[] = await dest.copyPages(
    source,
    group.map((p) => p.offset),
  )
  group.forEach((p, i) => {
    for (const { slot, to } of links.get(p.offset) ?? []) {
      const link = batch[i].node.Annots()?.lookup(slot)
      if (link instanceof PDFDict) link.set(key('Dest'), dest.context.obj([batch[to].ref, 'Fit']))
    }
  })
  return batch
}
