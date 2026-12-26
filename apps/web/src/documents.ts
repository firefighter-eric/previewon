import {
  getDocument,
  GlobalWorkerOptions,
  PasswordResponses,
  PermissionFlag,
  type PDFDocumentProxy,
  type PDFPageProxy,
} from 'pdfjs-dist'
import { frame, type Page, type Metrics } from './geometry.ts'
import { simpleForm, type Form } from './forms'
import { filtered } from './filters'
const local = (file: string) => new URL(file, document.baseURI).href
GlobalWorkerOptions.workerSrc = local('./pdf.worker.min.mjs')
export const accept = '.pdf,.png,.jpeg,.jpg,.webp,.gif,.bmp,.avif,.heic,.heif,.tif,.tiff'
export const byteLimit = 512 * 1024 * 1024
export const maxPixels = 48_000_000
export type PasswordPrompt = (name: string, retry: boolean) => Promise<string | null>
export interface Chapter {
  label: string
  page: number
  depth: number
}
export interface PageText {
  text: string
  offsets: number[]
  content: Awaited<ReturnType<PDFPageProxy['getTextContent']>>
}
export interface Asset {
  id: number
  name: string
  file: File
  count: number
  format: string
  reason: string
  image?: ImageBitmap
  pdf?: PDFDocumentProxy
  outlineReady?: Promise<void>
  onMetrics?: () => void
  form?: Form
  sizes: Metrics[]
  outline: Chapter[]
  title?: string
  author?: string
  encrypted: boolean
  canPrint: boolean
  canCopy: boolean
  texts: Map<number, Promise<PageText>>
  annotations: Map<number, Promise<any[]>>
}
export function metrics(width: number, height: number): Metrics {
  return { width, height, box: [0, 0, width, height], turns: 0, unit: 1 }
}
function size(page: PDFPageProxy): Metrics {
  const [x, y, r, t] = page.view
  const width = (r - x) * page.userUnit,
    height = (t - y) * page.userUnit
  if (!(width > 0 && height > 0 && width <= 1_000_000 && height <= 1_000_000)) throw Error('页面尺寸无效')
  return { width, height, turns: (page.rotate / 90 + 4) % 4, box: [x, y, r, t], unit: page.userUnit }
}

export async function destination(pdf: PDFDocumentProxy, target: unknown) {
  try {
    const dest = typeof target === 'string' ? await pdf.getDestination(target) : target
    if (!Array.isArray(dest) || dest.length === 0) return
    const page = typeof dest[0] === 'number' ? dest[0] : await pdf.getPageIndex(dest[0])
    if (Number.isInteger(page) && page >= 0 && page < pdf.numPages) return page
  } catch {
    /* An invalid or remote destination has no local page. */
  }
}
async function chapters(pdf: PDFDocumentProxy): Promise<Chapter[]> {
  const root = await pdf.getOutline()
  const items: Chapter[] = []
  let budget = 5000
  async function walk(children: typeof root, depth: number) {
    if (depth > 24) return
    for (const entry of children || []) {
      if (--budget < 0) return
      try {
        const page = await destination(pdf, entry.dest)
        if (page !== undefined) items.push({ label: entry.title.slice(0, 400), page, depth })
      } catch {
        /* Ignore broken destinations, never open embedded URLs. */
      }
      await walk(entry.items, depth + 1)
    }
  }
  await walk(root, 0)
  return items
}

function base(file: File, id: number): Asset {
  return {
    id,
    file,
    name: file.name,
    count: 1,
    format: 'PDF',
    reason: '',
    sizes: [],
    outline: [],
    encrypted: false,
    canCopy: true,
    canPrint: true,
    texts: new Map(),
    annotations: new Map(),
  }
}
export function blank(id: number, w: number, h: number) {
  const a = base(new File([], '空白页'), id)
  a.sizes = [metrics(w, h)]
  return a
}
export async function decode(file: File, id: number, prompt: PasswordPrompt): Promise<Asset> {
  if (file.size > byteLimit || !file.size) throw Error('文件为空或超出 512 MB 上限')
  const a = base(file, id)
  if (!(await file.slice(0, 1024).text()).includes('%PDF-')) {
    let image: ImageBitmap
    try {
      image = await createImageBitmap(file)
    } catch {
      throw Error('当前浏览器无法解码“' + file.name + '”，请使用 PDF、PNG、JPEG 或 WebP')
    }
    if (image.width * image.height > maxPixels || Math.max(image.width, image.height) > 32768) {
      image.close()
      throw Error('图片尺寸过大')
    }
    a.image = image
    a.sizes = [metrics(image.width, image.height)]
    a.format = (file.type.split('/')[1] || file.name.split('.').pop() || 'image').toUpperCase()
    return a
  }
  const task = getDocument({
    data: new Uint8Array(await file.arrayBuffer()),
    isEvalSupported: false,
    stopAtErrors: false,
    cMapUrl: local('./cmaps/'),
    cMapPacked: true,
    standardFontDataUrl: local('./standard_fonts/'),
    wasmUrl: local('./wasm/'),
    iccUrl: local('./iccs/'),
    maxImageSize: maxPixels,
  })
  let cancelled = false
  task.onPassword = async (update: (password: string | Error) => void, reason: number) => {
    const value = await prompt(file.name, reason === PasswordResponses.INCORRECT_PASSWORD)
    if (value === null) {
      cancelled = true
      update(Error('已取消打开'))
    } else {
      a.encrypted = true
      update(value)
    }
  }
  try {
    const pdf = await task.promise
    a.pdf = pdf
    a.count = pdf.numPages
    if (a.count < 1 || a.count > 20_000) throw Error('一次最多打开 20,000 页')
    const [first, permissions, meta, fields, attachments] = await Promise.all([
      pdf.getPage(1),
      pdf.getPermissions(),
      pdf.getMetadata().catch(() => null),
      pdf.getFieldObjects().catch(() => ({ unknown: true })),
      pdf.getAttachments().catch(() => ({ unknown: true })),
    ])
    const info = meta?.info as Record<string, unknown> | undefined
    a.title = typeof info?.Title === 'string' ? info.Title : ''
    a.author = typeof info?.Author === 'string' ? info.Author : ''
    a.encrypted ||= !!info?.EncryptFilterName || !!permissions
    a.canPrint =
      !permissions ||
      permissions.includes(PermissionFlag.PRINT) ||
      permissions.includes(PermissionFlag.PRINT_HIGH_QUALITY)
    a.canCopy = !permissions || permissions.includes(PermissionFlag.COPY)
    if (a.encrypted) a.reason = '受保护的 PDF'
    else if (info?.IsSignaturesPresent || info?.IsXFAPresent) a.reason = '含签名或 XFA 表单'
    else if (attachments && Object.keys(attachments).length) a.reason = '含附件的 PDF'
    else if (info?.IsAcroFormPresent || (fields && Object.keys(fields).length)) {
      if (fields && !('unknown' in fields)) a.form = await simpleForm(pdf, fields).catch(() => undefined)
      a.reason = a.form ? '仅允许填写表单' : '含复杂表单或签名'
    }
    a.sizes = new Array(a.count).fill(size(first))
    if (a.count <= 64) {
      await Promise.all(
        a.sizes.map(async (_, i) => {
          if (i) a.sizes[i] = size(await pdf.getPage(i + 1))
        }),
      )
    }
    return a
  } catch (e) {
    await task.destroy().catch(() => {})
    if (cancelled) throw Error('已取消打开')
    if (e instanceof Error && e.name === 'InvalidPDFException') throw Error('文档损坏或格式不正确')
    throw e
  }
}

// Long documents initially use the first page's dimensions. A visible or
// exported page takes priority over the background walk.
export async function ensureMetrics(a: Asset, offset: number, notify = true) {
  if (!a.pdf || !offset || a.sizes[offset] !== a.sizes[0]) return false
  const next = size(await a.pdf.getPage(offset + 1))
  const old = a.sizes[offset]
  if (old !== a.sizes[0]) return false
  a.sizes[offset] = next
  const dirty =
    old.width !== next.width ||
    old.height !== next.height ||
    old.turns !== next.turns ||
    old.unit !== next.unit ||
    old.box.join() !== next.box.join()
  if (dirty && notify) a.onMetrics?.()
  return dirty
}

export async function indexAsset(a: Asset, changed: () => void, live: () => boolean) {
  if (!a.pdf) return
  a.onMetrics = () => {
    if (live()) changed()
  }
  a.outlineReady = chapters(a.pdf)
    .then((list) => {
      if (live()) {
        a.outline = list
        changed()
      }
    })
    .catch(() => {})
  if (a.count > 64) {
    for (let start = 1; start < a.count && live(); start += 12) {
      let dirty = false
      await Promise.all(
        Array.from({ length: Math.min(12, a.count - start) }, async (_, n) => {
          const i = n + start
          try {
            if (await ensureMetrics(a, i, false)) dirty = true
          } catch {
            /* A damaged page gets its own error state in the viewer. */
          }
        }),
      )
      if (dirty && live()) changed()
      await new Promise((resolve) => setTimeout(resolve, 16))
    }
  }
  await a.outlineReady
}

export function release(a: Asset) {
  a.onMetrics = undefined
  a.image?.close()
  a.texts.clear()
  a.annotations.clear()
  if (a.pdf) void a.pdf.destroy().catch(() => {})
}
export function textAt(a: Asset, offset: number): Promise<PageText> {
  const previous = a.texts.get(offset)
  if (previous) return previous
  const entry = (async () => {
    const content = await (await a.pdf!.getPage(offset + 1)).getTextContent()
    const offsets: number[] = []
    let text = ''
    for (const run of content.items) {
      if (!('str' in run)) continue
      offsets.push(text.length)
      text += run.str + (run.hasEOL ? '\n' : '')
    }
    return { text, offsets, content }
  })()
  if (a.texts.size >= 64) a.texts.delete(a.texts.keys().next().value!)
  a.texts.set(offset, entry)
  return entry
}
export function annotationsAt(a: Asset, offset: number): Promise<any[]> {
  if (!a.pdf) return Promise.resolve([])
  const cached = a.annotations.get(offset)
  if (cached) return cached
  const entry = a.pdf.getPage(offset + 1).then((page) => page.getAnnotations())
  if (a.annotations.size >= 128) a.annotations.delete(a.annotations.keys().next().value!)
  a.annotations.set(offset, entry)
  return entry
}

export function canvasSize(w: number, h: number, cap = 16_000_000) {
  const k = Math.min(1, Math.sqrt(cap / (w * h)), 16384 / w, 16384 / h)
  return { w: Math.max(1, Math.round(w * k)), h: Math.max(1, Math.round(h * k)) }
}
export async function renderTo(
  canvas: HTMLCanvasElement,
  a: Asset,
  p: Page,
  signal: AbortSignal,
  opaque = false,
) {
  await ensureMetrics(a, p.offset)
  signal.throwIfAborted()
  const f = frame(a.sizes[p.offset], p)
  const ctx = canvas.getContext('2d', { alpha: !opaque })!
  const sx = canvas.width / f.width,
    sy = canvas.height / f.height
  if (opaque || !a.image) {
    ctx.fillStyle = 'white'
    ctx.fillRect(0, 0, canvas.width, canvas.height)
  }
  if (a.pdf) {
    const page = await a.pdf.getPage(p.offset + 1)
    signal.throwIfAborted()
    const viewport = page.getViewport({ scale: 1, rotation: f.turns * 90 })
    const render = page.render({
      canvas,
      canvasContext: ctx,
      viewport,
      transform: [sx, 0, 0, sy, -f.x * sx, -f.y * sy],
      background: 'white',
    })
    const stop = () => render.cancel()
    signal.addEventListener('abort', stop, { once: true })
    try {
      await render.promise
    } finally {
      signal.removeEventListener('abort', stop)
    }
  } else if (a.image) {
    const style = p.layer.style
    const bitmap = await filtered(a.image, style, Math.max(sx, sy), signal)
    if (signal.aborted) {
      if (bitmap !== a.image) bitmap.close()
      signal.throwIfAborted()
    }
    ctx.save()
    ctx.scale(sx, sy)
    ctx.translate(f.w / 2 - f.x, f.h / 2 - f.y)
    ctx.rotate((f.turns * Math.PI) / 2)
    ctx.scale(style.flipX ? -1 : 1, style.flipY ? -1 : 1)
    ctx.imageSmoothingQuality = 'high'
    try {
      ctx.drawImage(bitmap, -a.image.width / 2, -a.image.height / 2, a.image.width, a.image.height)
    } finally {
      ctx.restore()
      if (bitmap !== a.image) bitmap.close()
    }
  }
}
