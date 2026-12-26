// Browser bridge for the same C ABI as bindings/swift. No generated glue,
// imports or host filesystem. Never retain a view after Rust grows memory.
export interface Point {
  x: number
  y: number
}
export interface Rect extends Point {
  width: number
  height: number
}
export const FULL: Rect = { x: 0, y: 0, width: 1, height: 1 }
export const kinds = [
  'highlight',
  'underline',
  'strikeOut',
  'rectangle',
  'ellipse',
  'line',
  'arrow',
  'ink',
  'text',
  'note',
  'signature',
  'star',
  'polygon',
] as const
export type Kind = (typeof kinds)[number]
export interface Mark {
  kind: Kind
  color: number
  fill: number
  traits: number
  weight: number
  size: number
  bounds: Rect
  text: string
  points: Point[]
  strokeLengths?: number[]
}
const channels = ['exposure', 'brightness', 'contrast', 'saturation', 'warmth', 'sharpness'] as const
export type Style = Record<(typeof channels)[number], number> & {
  flipX: boolean
  flipY: boolean
  bookmarked: boolean
  background: number
}
export const neutral: Style = {
  exposure: 0,
  brightness: 0,
  contrast: 0,
  saturation: 0,
  warmth: 0,
  sharpness: 0,
  flipX: false,
  flipY: false,
  bookmarked: false,
  background: 0,
}
export interface Layer {
  version: number
  marks: Mark[]
  style: Style
  fields?: Map<number, string>
}
export interface Page {
  id: number
  source: number
  offset: number
  turns: number
  crop: Rect
  layer: Layer
}
export interface Snapshot {
  revision: number
  dirty: boolean
  readOnly: boolean
  canUndo: boolean
  canRedo: boolean
  pages: Page[]
}
export interface Source {
  id: number
  count: number
}
export const actions = { move: 1, remove: 2, duplicate: 3, left: 4, right: 5, undo: 7, redo: 8 }
export type Action = keyof typeof actions
const errors = [
  '',
  '无法读取内核缓冲区',
  '文档不能为空',
  '来源无效',
  '超出页面、文字或笔迹上限',
  '找不到指定页',
  '请至少保留一页',
  '没有可撤销或重做的操作',
  '选区超出页面',
  '文档仅供查看',
  '标记数据不完整',
  '文档已更新，请重新导出',
]
function check(n: number) {
  if (n < 0) throw Error(errors[-n] || '内核操作失败')
  return n
}
const empty: Layer = { version: 0, marks: [], style: neutral }
const decoder = new TextDecoder('utf-8', { fatal: true })
const encoder = new TextEncoder()
const MARK_BYTES = 80
const CONTINUATION = 1 << 4

// Present one resizable object while keeping each pen lift in the ABI and PDF.
export function strokes(mark: Mark) {
  const lengths = mark.strokeLengths
  if (!lengths) return [mark.points]
  if (mark.kind !== 'signature' || !lengths.length || lengths.length > 2048) throw Error('签名笔画无效')
  let offset = 0
  const parts = lengths.map((n) => {
    if (index(n) < 2 || offset + n > mark.points.length) throw Error('签名笔画无效')
    const points = mark.points.slice(offset, offset + n)
    offset += n
    return points
  })
  if (offset !== mark.points.length) throw Error('签名笔画不完整')
  return parts
}
const u32 = (d: DataView, p: number) => d.getUint32(p, true)
const u64 = (d: DataView, p: number) => Number(d.getBigUint64(p, true))
const f64 = (d: DataView, p: number) => d.getFloat64(p, true)
function readRect(d: DataView, p: number): Rect {
  return { x: f64(d, p), y: f64(d, p + 8), width: f64(d, p + 16), height: f64(d, p + 24) }
}
function putRect(d: DataView, p: number, r: Rect) {
  for (const [i, n] of [r.x, r.y, r.width, r.height].entries()) d.setFloat64(p + i * 8, n, true)
}
function index(n: number) {
  if (!Number.isSafeInteger(n) || n < 0 || n > 0xffffffff) throw Error('无效的位置')
  return n
}
type Api = Record<`po_${string}`, (...args: (number | bigint)[]) => number> & { memory: WebAssembly.Memory }
export type Engine = WebAssembly.Instance

export async function instantiate(bytes: BufferSource): Promise<Engine> {
  return (await WebAssembly.instantiate(bytes, {})).instance
}

function putStyle(d: DataView, p: number, value: Style) {
  if (!Number.isInteger(value.background) || value.background < 0 || value.background > 150)
    throw Error('背景容差无效')
  channels.forEach((k, c) => d.setFloat64(p + c * 8, value[k], true))
  d.setUint8(p + 48, +value.flipX)
  d.setUint8(p + 49, +value.flipY)
  d.setUint8(p + 50, +value.bookmarked)
  d.setUint8(p + 51, value.background)
}

export function adjustRGBA(engine: Engine, rgba: Uint8ClampedArray, w: number, h: number, style: Style) {
  if (index(w) * index(h) > 48_000_000 || w * h * 4 !== rgba.length || w > 32768 || h > 32768 || !w || !h)
    throw Error('无效的图像尺寸')
  const api = engine.exports as Api,
    n = rgba.length + 64
  const ptr = api.po_buffer_new(n)
  if (!ptr) throw Error('本机内存不足')
  try {
    putStyle(new DataView(api.memory.buffer), ptr, style)
    new Uint8ClampedArray(api.memory.buffer, ptr + 64, rgba.length).set(rgba)
    const cleared = check(api.po_adjust_rgba(ptr + 64, rgba.length, w, h, ptr))
    rgba.set(new Uint8ClampedArray(api.memory.buffer, ptr + 64, rgba.length))
    return cleared
  } finally {
    api.po_buffer_free(ptr, n)
  }
}

export class Kernel {
  private api: Api
  private handle = 0
  private ptr = 0
  private capacity = 0
  private layers = new Map<number, Layer>()
  private prior: Page[] = []
  readonly maxPages: number

  readonly formOnly: boolean
  constructor(engine: Engine, sources: Source[], readOnly = false, formOnly = false) {
    if (formOnly && (sources.length !== 1 || readOnly)) throw Error('表单必须单独打开')
    this.formOnly = formOnly
    this.api = engine.exports as Api
    if (this.api.po_abi_version() !== 1) throw Error('请刷新页面以更新内核')
    this.maxPages = this.api.po_max_pages()
    try {
      const p = this.descriptors(sources)
      check(
        formOnly
          ? this.api.po_create_form(p, this.ptr)
          : this.api.po_create(p, sources.length, +readOnly, this.ptr),
      )
      this.handle = u32(this.view(), this.ptr)
    } catch (error) {
      this.dispose()
      throw error
    }
  }
  private view() {
    return new DataView(this.api.memory.buffer)
  }
  // One aligned allocation per session, grown on demand. The first 256
  // bytes are reserved for handles, small result records and geometry.
  private reserve(bytes: number) {
    if (bytes < 0 || bytes > 8 * 1024 * 1024) throw Error('编辑内容过大')
    if (this.capacity < bytes) {
      if (this.ptr) this.api.po_buffer_free(this.ptr, this.capacity)
      this.ptr = 0
      this.capacity = Math.max(4096, 2 ** Math.ceil(Math.log2(bytes)))
      this.ptr = this.api.po_buffer_new(this.capacity)
      if (!this.ptr) {
        this.capacity = 0
        throw Error('内存不足')
      }
    }
    return this.ptr + 256
  }
  private descriptors(sources: Source[]) {
    const p = this.reserve(256 + sources.length * 16)
    const d = this.view()
    sources.forEach(({ id, count }, n) => {
      d.setBigUint64(p + 16 * n, BigInt(index(id)), true)
      d.setUint32(p + 16 * n + 8, index(count), true)
    })
    return p
  }
  dispose() {
    if (this.handle) this.api.po_destroy(this.handle)
    if (this.ptr) this.api.po_buffer_free(this.ptr, this.capacity)
    this.ptr = this.capacity = this.handle = 0
    this.layers.clear()
    this.prior = []
  }
  review(pages: Page[], identities = new Map<number, number>()) {
    if (!this.handle || pages.length > this.maxPages) throw Error('页面列表无效')
    const n = pages.length
    const refs = this.reserve(256 + 24 * n),
      out = refs + 16 * n
    const input = this.view()
    pages.forEach(({ source, offset }, i) => {
      input.setBigUint64(refs + i * 16, BigInt(index(identities.get(source) ?? source)), true)
      input.setUint32(refs + i * 16 + 8, index(offset), true)
    })
    const count = check(this.api.po_review_pages(refs, n, out, n))
    const result = this.view()
    return Array.from({ length: count }, (_, i) => ({
      first: u32(result, out + i * 8),
      again: u32(result, out + i * 8 + 4),
    }))
  }
  snapshot(): Snapshot {
    check(this.api.po_state(this.handle, this.ptr))
    let d = this.view()
    const n = u32(d, this.ptr + 8)
    const state = {
      revision: u64(d, this.ptr),
      dirty: !!d.getUint8(this.ptr + 12),
      readOnly: !!d.getUint8(this.ptr + 13),
      canUndo: !!d.getUint8(this.ptr + 14),
      canRedo: !!d.getUint8(this.ptr + 15),
    }
    const base = this.reserve(256 + 64 * n + (this.formOnly ? 12 * 2048 : 0))
    check(this.api.po_copy_pages(this.handle, base, n))
    d = this.view()
    const pages: Page[] = []
    const layers = new Map<number, Layer>()
    for (let i = 0; i < n; i++) {
      const p = base + i * 64
      const id = u64(d, p),
        v = u32(d, p + 28),
        turns = u32(d, p + 20)
      const crop = readRect(d, p + 32)
      const cached = this.prior[i]
      const layer =
        v === 0 ? empty : (layers.get(v) ?? this.layers.get(v) ?? this.readLayer(i, v, base + 64 * n))
      if (v !== 0) layers.set(v, layer)
      if (
        cached &&
        cached.id === id &&
        cached.turns === turns &&
        cached.layer === layer &&
        cached.crop.x === crop.x &&
        cached.crop.y === crop.y &&
        cached.crop.width === crop.width &&
        cached.crop.height === crop.height
      ) {
        pages.push(cached)
      } else pages.push({ id, source: u64(d, p + 8), offset: u32(d, p + 16), turns, crop, layer })
    }
    this.layers = layers
    this.prior = pages
    return { ...state, pages }
  }
  private readLayer(i: number, version: number, scratch: number) {
    const ptr = this.ptr
    const count = check(this.api.po_page_style(this.handle, i, ptr))
    const d = this.view()
    const style = {
      ...neutral,
      flipX: !!d.getUint8(ptr + 48),
      flipY: !!d.getUint8(ptr + 49),
      bookmarked: !!d.getUint8(ptr + 50),
      background: d.getUint8(ptr + 51),
    }
    channels.forEach((k, c) => {
      style[k] = f64(d, ptr + c * 8)
    })
    const marks: Mark[] = []
    for (let j = 0; j < count; j++) {
      check(this.api.po_get_mark(this.handle, i, j, ptr))
      const text = decoder.decode(new Uint8Array(d.buffer, u32(d, ptr + 64), u32(d, ptr + 56)))
      const points: Point[] = []
      for (let k = 0; k < u32(d, ptr + 60); k++) {
        const p = u32(d, ptr + 68) + k * 16
        points.push({ x: f64(d, p), y: f64(d, p + 8) })
      }
      if (u32(d, ptr + 76) & CONTINUATION) {
        const prior = marks[marks.length - 1]
        if (prior?.kind !== 'signature') throw Error('签名笔画顺序无效')
        prior.strokeLengths ??= [prior.points.length]
        prior.strokeLengths.push(points.length)
        for (const point of points) prior.points.push(point)
        continue
      }
      marks.push({
        kind: kinds[u32(d, ptr + 48) - 1],
        color: u32(d, ptr + 52),
        fill: u32(d, ptr + 72),
        traits: u32(d, ptr + 76),
        weight: f64(d, ptr + 32),
        size: f64(d, ptr + 40),
        bounds: readRect(d, ptr),
        text,
        points,
      })
    }
    if (!this.formOnly) return { version, marks, style }
    const size = check(this.api.po_fields(this.handle, i, scratch, 2048))
    const fields = new Map<number, string>()
    for (let j = 0; j < size; j++) {
      const pos = scratch + j * 12
      fields.set(u32(d, pos), decoder.decode(new Uint8Array(d.buffer, u32(d, pos + 8), u32(d, pos + 4))))
    }
    return { version, marks, style, fields }
  }
  field(i: number, key: number, value?: string) {
    const buf = value === undefined ? undefined : encoder.encode(value)
    const ptr = buf ? this.reserve(buf.length + 256) : 0
    if (buf?.length) new Uint8Array(this.api.memory.buffer, ptr, buf.length).set(buf)
    return check(this.api.po_set_field(this.handle, index(i), index(key), ptr, buf?.length ?? 0))
  }
  edit(action: Action, i = 0, to = 0) {
    return check(this.api.po_edit(this.handle, actions[action], index(i), index(to)))
  }
  batch(action: Exclude<Action, 'undo' | 'redo'>, positions: number[], to = 0) {
    const ptr = this.reserve(256 + 4 * positions.length)
    const d = this.view()
    positions.forEach((p, i) => d.setUint32(ptr + 4 * i, index(p), true))
    return check(this.api.po_edit_pages(this.handle, actions[action], ptr, positions.length, index(to)))
  }
  insert(i: number, sources: Source[]) {
    const ptr = this.descriptors(sources)
    return check(this.api.po_insert(this.handle, index(i), ptr, sources.length))
  }
  crop(i: number, rect: Rect) {
    putRect(this.view(), this.ptr, rect)
    return check(this.api.po_crop(this.handle, index(i), this.ptr))
  }
  map(crop: Rect, selection: Rect, turns: number) {
    const d = this.view()
    putRect(d, this.ptr, crop)
    putRect(d, this.ptr + 32, selection)
    check(this.api.po_map_selection(this.ptr, this.ptr + 32, turns, this.ptr + 64))
    return readRect(this.view(), this.ptr + 64)
  }
  style(i: number, value: Style) {
    const d = this.view(),
      p = this.ptr
    putStyle(d, p, value)
    return check(this.api.po_set_style(this.handle, index(i), p))
  }
  splice(i: number, position: number, length: number, items: Mark[]) {
    // Public indices count logical marks. The C interface counts stroke
    // records. Read just the offsets, so this also works between snapshots.
    const countBefore = check(this.api.po_page_style(this.handle, index(i), this.ptr))
    const starts: number[] = []
    for (let j = 0; j < countBefore; j++) {
      check(this.api.po_get_mark(this.handle, i, j, this.ptr))
      if (!(u32(this.view(), this.ptr + 76) & CONTINUATION)) starts.push(j)
    }
    if (index(position) + index(length) > starts.length) throw Error('标记位置无效')
    starts.push(countBefore)
    const first = starts[position],
      remove = starts[position + length] - first
    if (items.length > 2048) throw Error('单页标记过多')
    const marks = items.flatMap((item) =>
      strokes(item).map((points, j) => ({ ...item, points, traits: item.traits | (j ? CONTINUATION : 0) })),
    )
    if (marks.length > 2048) throw Error('单页标记过多')
    const strings = marks.map((mark) => encoder.encode(mark.text))
    const count = marks.reduce((n, m, i) => n + MARK_BYTES + m.points.length * 16 + strings[i].length, 0)
    const ptr = this.reserve(count + 256)
    const d = this.view()
    let vertex = ptr + marks.length * MARK_BYTES
    let text = ptr + count - strings.reduce((n, s) => n + s.length, 0)
    marks.forEach((m, j) => {
      const p = ptr + MARK_BYTES * j
      putRect(d, p, m.bounds)
      d.setFloat64(p + 32, m.weight, true)
      d.setFloat64(p + 40, m.size, true)
      const data = strings[j]
      const values = [
        kinds.indexOf(m.kind) + 1,
        m.color,
        data.length,
        m.points.length,
        text,
        vertex,
        m.fill,
        m.traits,
      ]
      values.forEach((v, k) => d.setUint32(p + 48 + 4 * k, index(v), true))
      new Uint8Array(d.buffer, text, data.length).set(data)
      text += data.length
      for (const point of m.points) {
        d.setFloat64(vertex, point.x, true)
        d.setFloat64(vertex + 8, point.y, true)
        vertex += 16
      }
    })
    return check(
      this.api.po_splice_marks(this.handle, index(i), index(first), index(remove), ptr, marks.length),
    )
  }
  retains(source: number) {
    return !!check(this.api.po_retains_source(this.handle, BigInt(source)))
  }
  saved(revision: number) {
    check(this.api.po_mark_saved(this.handle, BigInt(revision)))
  }
}
