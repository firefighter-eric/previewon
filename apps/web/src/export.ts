import { PDFDocument, PDFName, PDFHexString, degrees, type PDFPage } from 'pdf-lib'
import { saveForm } from './forms'
import { copyLinkedPages } from './pdf-links'
import { addMarks } from './pdf-marks'
import { renderTo, canvasSize, ensureMetrics } from './documents'
import { type Workspace, type Output } from './workspace'
import { frame, FULL, type Page, type Rect } from './geometry'
import { paint } from './marks'

const png = 'image/png'
const bytes = async (blob: Blob) => new Uint8Array(await blob.arrayBuffer())
function encoded(canvas: HTMLCanvasElement, mime = png, quality = 0.94): Promise<Blob> {
  return new Promise((resolve, reject) =>
    canvas.toBlob(
      (result) => {
        if (result?.type === mime) resolve(result)
        else reject(Error('当前浏览器不支持这种尺寸或图片格式'))
      },
      mime,
      quality,
    ),
  )
}
function buildCanvas(w: number, h: number) {
  const canvas = document.createElement('canvas')
  canvas.width = w
  canvas.height = h
  return canvas
}
async function raster(
  m: Workspace,
  p: Page,
  w: number,
  h: number,
  opaque: boolean,
  redact?: Rect,
  withMarks = true,
) {
  const f = m.frame(p)
  const canvas = buildCanvas(w, h)
  await renderTo(canvas, m.asset(p), p, new AbortController().signal, opaque)
  const ctx = canvas.getContext('2d')!
  ctx.scale(w / f.width, h / f.height)
  if (withMarks) for (const mark of p.layer.marks) paint(ctx, mark, f)
  if (redact) {
    ctx.resetTransform()
    ctx.fillStyle = '#000'
    const x = Math.floor((redact.x * w) / f.width),
      y = Math.floor((redact.y * h) / f.height)
    ctx.fillRect(
      x,
      y,
      Math.ceil(((redact.x + redact.width) * w) / f.width) - x,
      Math.ceil(((redact.y + redact.height) * h) / f.height) - y,
    )
  }
  return canvas
}
export async function generate(m: Workspace, job: Output, signal?: AbortSignal): Promise<Blob> {
  if (m.state.readOnly || !m.active) throw Error('该文档仅供阅读')
  if (m.kernel?.formOnly) {
    if (job.type !== 'pdf' || job.subset || job.redact) throw Error('含表单的 PDF 只能整份导出')
    return saveForm(m.current!, m.pages)
  }
  if (job.type !== 'pdf') {
    const { width: w, height: h } = job
    if (!w || !h || w < 1 || h < 1 || w * h > 48_000_000 || Math.max(w, h) > 16384)
      throw Error('图片尺寸超出限制')
    const canvas = await raster(m, m.active, w, h, job.type === 'jpeg')
    return await encoded(canvas, 'image/' + job.type, job.quality)
  }
  const pages = job.subset ? m.indices.map((i) => m.pages[i]) : m.pages
  const original = m.asset(pages[0])
  if (
    !job.redact &&
    original.pdf &&
    pages.length === original.count &&
    pages.every(
      (p, i) =>
        p.source === original.id &&
        p.offset === i &&
        p.turns === 0 &&
        p.layer.version === 0 &&
        p.crop.width === 1 &&
        p.crop.height === 1,
    )
  )
    return original.file
  const activeID = m.active.id
  if (!job.redact) await Promise.all([...new Set(pages.map((p) => m.asset(p)))].map((a) => a.outlineReady))
  signal?.throwIfAborted()
  const dest = await PDFDocument.create()
  dest.setCreator('PreviewOn')
  const copies = new Map<number, PDFPage>()
  if (!job.redact) {
    const groups = new Map<number, Page[]>()
    for (const p of pages) {
      if (!m.asset(p).pdf) continue
      const group = groups.get(p.source) ?? []
      group.push(p)
      groups.set(p.source, group)
    }
    for (const group of groups.values()) {
      signal?.throwIfAborted()
      const a = m.asset(group[0])
      const source = await PDFDocument.load(await a.file.arrayBuffer(), {
        updateMetadata: false,
        parseSpeed: 1000,
      })
      const batch = await copyLinkedPages(dest, source, a, group)
      group.forEach((p, j) => copies.set(p.id, batch[j]))
    }
  }
  const entries: { page: PDFPage; title: string }[] = []
  const seen = new Set<string>()
  for (const [i, p] of pages.entries()) {
    signal?.throwIfAborted()
    const a = m.asset(p)
    await ensureMetrics(a, p.offset)
    const metrics = m.metrics(p)
    const f = frame(metrics, p)
    let page: PDFPage
    if (job.redact) {
      const scale = a.image ? 1 : 2
      const { w, h } = canvasSize(f.width * scale, f.height * scale, 24_000_000)
      const canvas = await raster(m, p, w, h, true, p.id === activeID ? job.redact : undefined)
      const image = await dest.embedPng(await bytes(await encoded(canvas)))
      page = dest.addPage([f.width, f.height])
      page.drawImage(image, { x: 0, y: 0, width: f.width, height: f.height })
      canvas.width = 0
    } else {
      let x = 0,
        y = 0,
        w = metrics.width,
        h = metrics.height
      if (a.pdf) {
        page = dest.addPage(copies.get(p.id)!)
        const [left, bottom, right, top] = metrics.box
        x = left + (right - left) * p.crop.x
        y = bottom + (top - bottom) * p.crop.y
        w = (right - left) * p.crop.width
        h = (top - bottom) * p.crop.height
      } else {
        page = dest.addPage([w, h])
        if (a.image) {
          const unrotated = { ...p, turns: 0, crop: FULL }
          const size = canvasSize(w, h, 48_000_000)
          const original = await raster(m, unrotated, size.w, size.h, false, undefined, false)
          const image = await dest.embedPng(await bytes(await encoded(original)))
          page.drawImage(image, { x: 0, y: 0, width: w, height: h })
          original.width = 0
        }
        x = p.crop.x * w
        y = p.crop.y * h
        w *= p.crop.width
        h *= p.crop.height
      }
      page.setRotation(degrees(f.turns * 90))
      page.setCropBox(x, y, w, h)
      if (p.layer.marks.length) await addMarks(dest, page, p, metrics)
    }
    if (!job.redact) {
      const key = p.source + '/' + p.offset
      if (!seen.has(key)) {
        for (const ch of a.outline) if (ch.page === p.offset) entries.push({ page, title: ch.label })
        seen.add(key)
      }
      if (p.layer.style.bookmarked) entries.push({ page, title: '书签 · 第 ' + (i + 1) + ' 页' })
    }
    if (i % 8 === 7) {
      if (!signal && m.busy) {
        m.busy = '正在导出 ' + (i + 1) + ' / ' + pages.length + '…'
        m.notify()
      }
      await new Promise((resolve) => setTimeout(resolve, 0))
    }
  }
  if (entries.length) outline(dest, entries)
  const expected = dest
    .getPages()
    .map((p) => ({ box: p.getCropBox(), turns: p.getRotation().angle, count: p.node.Annots()?.size() ?? 0 }))
  const data = await dest.save({
    useObjectStreams: false,
    objectsPerTick: 1000,
    updateFieldAppearances: false,
  })
  signal?.throwIfAborted()
  const check = await PDFDocument.load(data, { updateMetadata: false, parseSpeed: 1000 })
  if (check.getPageCount() !== pages.length) throw Error('导出验证失败，页数不一致')
  for (const [i, page] of check.getPages().entries()) {
    const { box, turns, count } = expected[i]
    const actual = page.getCropBox()
    if (
      page.getRotation().angle !== turns ||
      Math.abs(actual.width - box.width) > 0.001 ||
      Math.abs(actual.height - box.height) > 0.001 ||
      Math.abs(actual.x - box.x) > 0.001 ||
      Math.abs(actual.y - box.y) > 0.001 ||
      (page.node.Annots()?.size() ?? 0) !== count
    ) {
      throw Error('导出验证失败，请检查第 ' + (i + 1) + ' 页的尺寸和批注')
    }
  }
  if (entries.length && !check.catalog.has(PDFName.of('Outlines'))) throw Error('无法确认文档目录已写入')
  return new Blob([new Uint8Array(data)], { type: 'application/pdf' })
}
function outline(pdf: PDFDocument, entries: { page: PDFPage; title: string }[]) {
  const c = pdf.context
  const nodes = entries.map(() => c.nextRef())
  const root = c.register(
    c.obj({ Type: 'Outlines', First: nodes[0], Last: nodes.at(-1), Count: entries.length }),
  )
  entries.forEach(({ title, page }, i) => {
    c.assign(
      nodes[i],
      c.obj({
        Title: PDFHexString.fromText(title),
        Parent: root,
        Prev: nodes[i - 1],
        Next: nodes[i + 1],
        Dest: [page.ref, 'Fit'],
      }),
    )
  })
  pdf.catalog.set(PDFName.of('Outlines'), root)
}
export function download(blob: Blob, job: Output) {
  const href = URL.createObjectURL(blob)
  const a = document.createElement('a')
  a.href = href
  a.download =
    job.name
      .trim()
      .replace(/[\/\\:*?"<>|\x00-\x1f]/g, '_')
      .replace(/\.(pdf|png|jpe?g|webp)$/i, '') +
    '.' +
    (job.type === 'jpeg' ? 'jpg' : job.type)
  document.body.append(a)
  a.click()
  a.remove()
  setTimeout(() => URL.revokeObjectURL(href), 60000)
}
export async function print(m: Workspace) {
  if (!m.current?.canPrint) throw Error('文档不允许打印')
  const blob = m.state.readOnly ? m.current.file : await m.fullPDF()
  const url = URL.createObjectURL(blob)
  const frame = document.createElement('iframe')
  frame.style.cssText = 'position:fixed;width:1px;height:1px;right:0;bottom:0;border:none;opacity:0'
  frame.title = '打印预览'
  const cleanup = () => {
    frame.remove()
    URL.revokeObjectURL(url)
  }
  frame.onload = () => {
    try {
      frame.contentWindow?.focus()
      frame.contentWindow?.print()
    } catch {
      m.message('请打开导出的副本打印')
    }
  }
  frame.src = url
  document.body.appendChild(frame)
  setTimeout(cleanup, 180000)
}
