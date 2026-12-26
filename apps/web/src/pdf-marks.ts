import {
  PDFHexString,
  PDFName,
  PDFString,
  drawImage,
  drawSvgPath,
  degrees,
  rgb,
  LineCapStyle,
  LineJoinStyle,
  setLineJoin,
  type PDFDocument,
  type PDFPage,
  type PDFOperator,
} from 'pdf-lib'
import { frame, toPage, strokes, type Page, type Point, type Metrics, type Kind } from './geometry'
import { inView, regular, isText, shapes, paint } from './marks'
import { canvasSize } from './documents'

const subtype: Record<Kind, string> = {
  highlight: 'Highlight',
  underline: 'Underline',
  strikeOut: 'StrikeOut',
  rectangle: 'Square',
  ellipse: 'Circle',
  line: 'Line',
  arrow: 'Line',
  ink: 'Ink',
  signature: 'Ink',
  text: 'FreeText',
  note: 'Text',
  star: 'Polygon',
  polygon: 'Polygon',
}
function channels(rgb: number): [number, number, number] {
  return [((rgb >> 16) & 255) / 255, ((rgb >> 8) & 255) / 255, (rgb & 255) / 255]
}
function color(hex: string | undefined) {
  return hex ? rgb(...channels(parseInt(hex.slice(1), 16))) : undefined
}
const rotated = (angle: number) => degrees(90 * angle)

// The appearance is expressed in original PDF coordinates. Its bounding box
// matches /Rect, so an independent reader can display it without our kernel.
export async function addMarks(doc: PDFDocument, page: PDFPage, p: Page, metrics: Metrics) {
  const c = doc.context,
    f = frame(metrics, p),
    turn = f.turns
  const [left, bottom, right, top] = metrics.box,
    W = right - left,
    H = top - bottom
  const point = (q: Point) => [left + W * q.x, bottom + H * q.y]
  const [x0, y0] = point(p.crop),
    x1 = x0 + p.crop.width * W,
    y1 = y0 + p.crop.height * H
  const transform = {
    x: [x0, x0, x1, x1][turn],
    y: [y1, y0, y0, y1][turn],
    scale: 1 / metrics.unit,
    rotate: rotated(turn),
  }
  // Cloned pages can share the same source Annots array. A copied page's
  // new annotations must never leak back into another copy of that page.
  const existing = page.node.Annots()
  const annots = existing?.clone(c) ?? c.obj([])
  page.node.set(PDFName.of('Annots'), annots)
  for (const [i, m] of p.layer.marks.entries()) {
    const { kind, bounds } = m
    const [x, y] = point(bounds)
    const w = W * bounds.width,
      h = H * bounds.height
    const thickness = m.weight / metrics.unit
    const extra =
      isText(kind) || kind === 'highlight'
        ? 0
        : kind === 'arrow'
          ? thickness * 2.7 + 3 / metrics.unit
          : thickness * 0.6
    const rect = [x - extra, y - extra, x + w + extra, y + h + extra]
    const verts = m.points.flatMap(point)
    const appearance: PDFOperator[] = [setLineJoin(LineJoinStyle.Round)]
    const resources = c.obj({})
    if (isText(kind)) {
      // Keep Unicode in /Contents and embed a compact visual for platforms
      // without the same font. No system font files are copied into the PDF.
      const region = inView(bounds, f)
      const dim = canvasSize(region.width * 3, region.height * 3, 2_000_000)
      const stamp = document.createElement('canvas')
      stamp.width = dim.w
      stamp.height = dim.h
      const ctx = stamp.getContext('2d')!
      ctx.scale(dim.w / region.width, dim.h / region.height)
      ctx.translate(-region.x, -region.y)
      paint(ctx, m, f)
      const blob = await new Promise<Blob>((resolve, reject) =>
        stamp.toBlob((b) => (b ? resolve(b) : reject(Error('无法生成文字批注')))),
      )
      const image = await doc.embedPng(await blob.arrayBuffer())
      stamp.width = 0
      resources.set(PDFName.of('XObject'), c.obj({ TextImage: image.ref }))
      appearance.push(
        ...drawImage('TextImage', {
          x: [x, x + w, x + w, x][turn],
          y: [y, y, y + h, y + h][turn],
          width: region.width / metrics.unit,
          height: region.height / metrics.unit,
          rotate: rotated(turn),
          xSkew: degrees(0),
          ySkew: degrees(0),
        }),
      )
    } else {
      for (const part of shapes(m, f)) {
        if (part.opacity)
          resources.set(
            PDFName.of('ExtGState'),
            c.obj({ Highlight: { Type: 'ExtGState', ca: part.opacity, CA: part.opacity, BM: 'Multiply' } }),
          )
        appearance.push(
          ...drawSvgPath(part.d, {
            ...transform,
            color: color(part.fill),
            borderColor: color(part.stroke),
            borderWidth: part.weight ?? 0,
            borderLineCap: LineCapStyle.Round,
            graphicsState: part.opacity ? 'Highlight' : undefined,
          }),
        )
      }
    }
    const ap = c.register(c.formXObject(appearance, { BBox: rect, Resources: resources }))
    const annotation = c.obj({
      Type: 'Annot',
      Subtype: subtype[kind],
      Rect: rect,
      F: 4,
      NM: PDFString.of('PreviewOn-' + p.id + '-' + i),
      AP: { N: ap },
      C: channels(m.color),
      Border: [0, 0, isText(kind) ? 0 : thickness],
      BS: { W: isText(kind) ? 0 : thickness, S: 'S' },
      Contents: m.text ? PDFHexString.fromText(m.text) : undefined,
      IC: m.fill && !isText(kind) ? channels(m.fill) : undefined,
    })
    switch (kind) {
      case 'highlight':
      case 'underline':
      case 'strikeOut': {
        const r = inView(bounds, f)
        const quad = [
          { x: r.x, y: r.y },
          { x: r.x + r.width, y: r.y },
          { x: r.x, y: r.y + r.height },
          { x: r.x + r.width, y: r.y + r.height },
        ]
        annotation.set(PDFName.of('QuadPoints'), c.obj(quad.flatMap((q) => point(toPage(q, f)))))
        break
      }
      case 'ink':
      case 'signature':
        annotation.set(PDFName.of('InkList'), c.obj(strokes(m).map((line) => line.flatMap(point))))
        break
      case 'line':
      case 'arrow':
        annotation.set(PDFName.of('L'), c.obj(verts))
        annotation.set(PDFName.of('LE'), c.obj(['None', kind === 'arrow' ? 'OpenArrow' : 'None']))
        break
      case 'star':
      case 'polygon': {
        const points =
          kind === 'star' ? regular(inView(bounds, f), true).flatMap((q) => point(toPage(q, f))) : verts
        annotation.set(PDFName.of('Vertices'), c.obj(points))
        break
      }
      case 'note':
        annotation.set(PDFName.of('Name'), PDFName.of('Note'))
        break
      case 'text': {
        const ds =
          '/Helv ' +
          (m.size / metrics.unit).toFixed(2) +
          ' Tf ' +
          channels(m.color)
            .map((n) => n.toFixed(4))
            .join(' ') +
          ' rg'
        annotation.set(PDFName.of('DA'), PDFString.of(ds))
        annotation.set(PDFName.of('Q'), c.obj(m.traits >> 2))
        break
      }
    }
    annots.push(c.register(annotation))
  }
}
