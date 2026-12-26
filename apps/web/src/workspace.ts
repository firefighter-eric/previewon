import { type Widget } from './forms'
import {
  blank,
  byteLimit,
  decode,
  indexAsset,
  release,
  textAt,
  annotationsAt,
  type Asset,
} from './documents.ts'
import {
  Kernel,
  frame,
  clamp,
  range,
  FULL,
  filename,
  rectBy,
  toView,
  union,
  type Style,
  type Rect,
  type Mark,
  type Kind,
  type Action,
  type Page,
  type Engine,
  type Snapshot,
} from './geometry.ts'

// Compatibility radicals found in some macOS-generated PDFs occupy one UTF-16 unit.
function normalizeRuns(s: string) {
  return s.replace(/[\u2E80-\u2FD5\uF900-\uFAFF\uFF01-\uFF5E]/gu, (c) => {
    const n = c.normalize('NFKC')
    return n.length === c.length ? n : c
  })
}
export const modes = {
  none: '隐藏边栏',
  thumbs: '缩略图',
  outline: '目录',
  annotations: '高亮标记和备注',
  bookmarks: '书签',
  grid: '缩图清单',
  results: '搜索结果',
}
export type Sidebar = keyof typeof modes
export type Layout = 'continuous' | 'single' | 'pair'
export type Tool = 'select' | 'area' | 'sketch' | 'pointer' | Kind
export type Zoom = 'width' | 'fit' | 'auto' | number
export interface Hit {
  index: number
  start: number
  end: number
  before: string
  match: string
  after: string
}
export interface Location {
  index: number
  title: string
  depth?: number
  mark?: number
  rect?: Rect
}
export interface Output {
  name: string
  type: 'pdf' | 'png' | 'jpeg' | 'webp'
  width?: number
  height?: number
  quality?: number
  subset?: boolean
  redact?: Rect
}
export interface Draft {
  index: number
  position?: number
  item: Mark
}
export type Dialog =
  | 'goto'
  | 'export'
  | 'inspector'
  | 'text'
  | 'password'
  | 'confirm'
  | 'error'
  | 'adjust'
  | 'signature'
  | 'shortcuts'
  | 'review'
  | 'rename'
  | 'zoom'
  | 'redact'
  | 'background'
  | null
export const errorMessage = (error: unknown) =>
  error instanceof Error ? error.message : '无法完成操作，请重试'
export const names: Record<Kind, string> = {
  highlight: '高亮标记',
  underline: '下划线',
  strikeOut: '删除线',
  rectangle: '矩形',
  ellipse: '椭圆',
  line: '直线',
  arrow: '箭头',
  ink: '绘制',
  text: '文本',
  note: '备注',
  signature: '签名',
  star: '星形',
  polygon: '多边形',
}
const empty: Snapshot = {
  pages: [],
  revision: 0,
  dirty: false,
  canUndo: false,
  canRedo: false,
  readOnly: false,
}
interface Selection {
  focus: number
  indices: number[]
  anchor: number
}
const one = (focus = 0): Selection => ({ focus, indices: [focus], anchor: focus })

export class Workspace {
  engine: Engine
  private revision = 0
  private listeners = new Set<() => void>()
  subscribe = (f: () => void) => {
    this.listeners.add(f)
    return () => {
      this.listeners.delete(f)
    }
  }
  version = () => this.revision
  notify = () => {
    this.revision++
    this.listeners.forEach((f) => f())
  }
  pendingSave?: number
  private reviewed?: { revision: number; blob: Blob }
  private timer = 0
  private searchTimer = 0
  private queryID = 0
  private selections = new Map<number, Selection>()
  private past: number[] = []
  private future: number[] = []
  private nextID = 1
  private answer?: (answer: string | null) => void
  assets = new Map<number, Asset>()
  state = empty
  kernel?: Kernel
  epoch = 0
  geometryVersion = 0
  title = 'PreviewOn'
  selection = one()
  sidebar: Sidebar = 'thumbs'
  previousSidebar: Sidebar = 'thumbs'
  beforeGrid: Sidebar = 'thumbs'
  sideWidth = 184
  narrow = window.innerWidth < 760
  drawer = false
  layout: Layout = 'continuous'
  zoom: Zoom = 'width'
  actualScale = 1
  command: { index: number; serial: number; center: boolean; region?: Rect } = {
    index: 0,
    serial: 0,
    center: false,
  }
  viewSize = { width: 0, height: 0 }
  loupe = false
  presenting = false
  enteredFullScreen = false
  filling = false
  markup = false
  tool: Tool = 'select'
  accent = 0xffd925
  highlight: Kind = 'highlight'
  highlightOn = false
  stroke = 0xe5353b
  fill = 0
  traits = 0
  weight = 3
  size = 20
  selectedMark = -1
  draft?: Draft
  area?: Rect
  pick?: { index: number; rects: Rect[] }
  busy = ''
  status = ''
  error = ''
  modal: Dialog = null
  prompt = ''
  minimized = false
  searchOpen = false
  query = ''
  results: Hit[] = []
  hit = 0
  searchedPages = 0
  searching = false
  caseSensitive = false
  wholeWords = false
  relevance = false
  focusSearch = 0
  revealHit = 0
  exportSelection = false
  exportType: 'pdf' | 'png' | 'jpeg' | 'webp' = 'pdf'
  settingsDraft?: Style
  opener?: HTMLInputElement
  insertMode = false
  constructor(engine: Engine) {
    this.engine = engine
  }
  get pages() {
    return this.state.pages
  }
  get index() {
    return this.selection.focus
  }
  get active() {
    return this.pages[this.index]
  }
  get current() {
    return this.active ? this.asset(this.active) : undefined
  }
  get marks() {
    return this.active?.layer.marks ?? []
  }
  get mark() {
    return this.marks[this.selectedMark]
  }
  get indices() {
    return this.selection.indices
  }
  get canSave() {
    return this.pages.length > 0 && !this.busy && !this.state.readOnly
  }
  get canEdit() {
    return this.canSave && !this.kernel?.formOnly
  }
  get image() {
    return !!this.current?.image
  }
  get visibleSidebar() {
    return this.sidebar !== 'none' && this.sidebar !== 'grid' && (!this.narrow || this.drawer)
  }
  asset(p: Page) {
    return this.assets.get(p.source)!
  }
  metrics(p: Page) {
    return this.asset(p).sizes[p.offset]
  }
  frame(p: Page) {
    return frame(this.metrics(p), p)
  }
  setModal(value: Dialog) {
    this.modal = value
    this.notify()
  }
  message(value: string) {
    clearTimeout(this.timer)
    this.pendingSave = undefined
    this.status = value
    this.notify()
    this.timer = window.setTimeout(() => {
      this.status = ''
      this.notify()
    }, 2600)
  }
  fail(error: unknown) {
    this.busy = ''
    this.error = errorMessage(error)
    if (this.error !== '已取消打开') this.modal = 'error'
    this.notify()
  }
  ask(mode: 'confirm' | 'password', title: string): Promise<string | null> {
    this.modal = mode
    this.prompt = title
    return new Promise((resolve) => {
      this.answer = resolve
      this.notify()
    })
  }
  dismiss(value: string | null = null) {
    const answer = this.answer
    this.answer = undefined
    this.modal = null
    this.draft = undefined
    this.settingsDraft = undefined
    answer?.(value)
    this.notify()
  }
  choose(insert = false) {
    const input = this.opener
    if (!input || this.busy) return
    input.value = ''
    this.insertMode = insert
    input.click()
  }
  async sample() {
    try {
      const response = await fetch('./Field-Notes.pdf')
      if (!response.ok) throw Error('找不到示例文档，请打开本地文件')
      await this.load([new File([await response.blob()], '北境手记.pdf', { type: 'application/pdf' })])
    } catch (e) {
      this.fail(e)
    }
  }
  private dispose() {
    ++this.queryID
    clearTimeout(this.searchTimer)
    this.kernel?.dispose()
    this.kernel = undefined
    for (const source of this.assets.values()) release(source)
    this.reviewed = undefined
    this.editingField = undefined
    this.assets.clear()
    this.state = empty
    this.selection = one()
    this.nextID = 1
    this.past = []
    this.future = []
    this.selections.clear()
    this.epoch++
    this.title = 'PreviewOn'
    this.filling = false
    this.loupe = false
    this.presenting = false
    this.markup = false
    this.tool = 'select'
    this.selectedMark = -1
    this.searchOpen = false
    this.query = ''
    this.results = []
    this.searching = false
    this.drawer = false
    this.minimized = false
    this.area = undefined
    this.pick = undefined
    this.highlightOn = false
    this.status = ''
    this.pendingSave = undefined
    clearTimeout(this.timer)
  }
  async close() {
    if (this.busy) return
    this.finishField()
    if (this.state.dirty && !(await this.ask('confirm', '关闭“' + this.title + '”并放弃未导出的更改？')))
      return
    this.dispose()
    this.notify()
  }
  async load(files: File[], insert = false) {
    if (this.busy || !files.length) return
    this.finishField()
    if (insert && !this.canEdit) {
      this.message('这份文档不能插入页面')
      return
    }
    if (!insert && this.state.dirty && !(await this.ask('confirm', '打开其他文档并放弃当前未导出的更改？')))
      return
    const entries: Asset[] = []
    try {
      if (
        files.length > 128 ||
        files.reduce(
          (s, f) => s + f.size,
          insert ? Array.from(this.assets.values()).reduce((s, a) => s + a.file.size, 0) : 0,
        ) > byteLimit
      )
        throw Error('一次最多打开 128 份文件，总大小不超过 512 MB')
      this.busy = '正在打开…'
      this.notify()
      let id = insert ? this.nextID : 1
      for (const file of files) {
        entries.push(
          await decode(file, id++, (name, retry) =>
            this.ask('password', (retry ? '密码错误，请重试。' : '') + '“' + name + '”需要密码。'),
          ),
        )
      }
      const reason = entries.find((asset) => asset.reason)?.reason
      if (reason && (insert || entries.length > 1)) throw Error(reason + '，请单独打开查看。')
      if (insert) {
        this.insert(entries)
      } else {
        const form = !!entries[0].form
        const kernel = new Kernel(this.engine, entries, !!reason && !form, form)
        this.dispose()
        this.kernel = kernel
        this.nextID = id
        this.filling = form
        for (const item of entries) this.assets.set(item.id, item)
        this.state = kernel.snapshot()
        this.title = entries.length === 1 ? files[0].name : '合并文档.pdf'
        this.sidebar = this.pages.length > 1 ? 'thumbs' : 'none'
        this.zoom = this.image ? 'auto' : 'width'
        this.layout = 'continuous'
        this.requestJump(0)
      }
      for (const item of entries) {
        void indexAsset(
          item,
          () => {
            this.geometryVersion++
            this.notify()
          },
          () => this.assets.get(item.id) === item,
        )
      }
    } catch (e) {
      for (const source of entries) if (this.assets.get(source.id) !== source) release(source)
      this.fail(e)
    } finally {
      this.busy = ''
      this.notify()
    }
  }
  insert(entries: Asset[]) {
    const at = this.indices.at(-1)! + 1
    const focus = this.kernel!.insert(at, entries)
    for (const a of entries) this.assets.set(a.id, a)
    this.nextID = entries.at(-1)!.id + 1
    if (this.sidebar !== 'grid') this.sidebar = 'thumbs'
    this.commit(focus)
  }
  insertBlank() {
    if (!this.canEdit) return
    const f = this.frame(this.active)
    try {
      this.insert([blank(this.nextID, f.width, f.height)])
    } catch (error) {
      this.fail(error)
    }
  }
  private requestJump(index: number, center = false, region?: Rect) {
    this.command = { index, serial: this.command.serial + 1, center, region }
  }
  get selectedRegion() {
    if (!this.active) return
    if (this.area) return this.area
    if (this.pick?.index === this.index && this.pick.rects.length) {
      const f = this.frame(this.active)
      return rectBy(this.pick.rects.reduce(union), (q) => toView(q, f))
    }
  }
  zoomRegion() {
    const rect = this.selectedRegion
    if (!rect || !rect.width || !rect.height || !this.viewSize.width) return
    this.zoom = clamp(
      Math.min((this.viewSize.width - 48) / rect.width, (this.viewSize.height - 48) / rect.height),
      0.02,
      20,
    )
    this.requestJump(this.index, false, rect)
    this.notify()
  }
  toggleLoupe() {
    this.loupe = !this.loupe
    if (this.loupe) {
      if (this.sidebar === 'grid') this.sidebar = this.beforeGrid
      this.tool = 'select'
      this.selectedMark = -1
      this.area = undefined
      this.highlightOn = false
    }
    this.notify()
  }
  present() {
    this.closeSearch()
    this.drawer = false
    this.loupe = false
    this.selectedMark = -1
    this.area = undefined
    this.presenting = true
    this.enteredFullScreen = !document.fullscreenElement
    if (this.enteredFullScreen && document.documentElement.requestFullscreen) {
      void document.documentElement.requestFullscreen().catch(() => {
        this.enteredFullScreen = false
      })
    }
    this.notify()
  }
  endShow() {
    if (!this.presenting) return
    this.presenting = false
    if (this.enteredFullScreen && document.fullscreenElement) void document.exitFullscreen().catch(() => {})
    this.enteredFullScreen = false
    this.requestJump(this.index)
    this.notify()
  }
  private navigate(index: number, selected: Selection, remember = true) {
    if (!this.pages[index]) return
    if (remember && index !== this.index) {
      this.past.push(this.active.id)
      if (this.past.length > 100) this.past.shift()
      this.future = []
    }
    this.selection = selected
    this.selectedMark = -1
    this.area = undefined
    this.pick = undefined
    this.requestJump(index)
    this.notify()
  }
  go(index: number, remember = true) {
    if (this.sidebar === 'grid') this.sidebar = this.beforeGrid
    this.drawer = false
    this.navigate(index, one(index), remember)
  }
  travel(forward: boolean) {
    const list = forward ? this.future : this.past
    while (list.length) {
      const id = list.pop()
      const i = this.pages.findIndex((p) => p.id === id)
      if (i >= 0 && i !== this.index) {
        ;(forward ? this.past : this.future).push(this.active.id)
        this.go(i, false)
        return
      }
    }
  }
  onScroll(index: number) {
    if (!this.busy && !this.modal && index !== this.index && this.pages[index] && this.sidebar !== 'grid') {
      this.selection = one(index)
      this.area = undefined
      this.pick = undefined
      this.selectedMark = -1
      this.notify()
    }
  }
  select(index: number, shift = false, toggle = false) {
    if (!this.pages[index]) return
    const anchor = this.selection.anchor
    let selected = one(index)
    if (shift) {
      const indices = Array.from(new Set([...(toggle ? this.indices : []), ...range(anchor, index)])).sort(
        (a, b) => a - b,
      )
      selected = { focus: index, indices, anchor }
    } else if (toggle) {
      const indices = this.indices.includes(index)
        ? this.indices.filter((i) => i !== index)
        : [...this.indices, index].sort((a, b) => a - b)
      if (!indices.length) return
      const focus = indices.includes(index) ? index : indices.at(-1)!
      selected = { focus, indices, anchor: focus }
    }
    if (!shift && !toggle) this.drawer = false
    this.navigate(selected.focus, selected)
  }
  selectAll() {
    this.selection = { ...this.selection, indices: this.pages.map((_, i) => i) }
    this.notify()
  }
  toggleSidebar(mode: Sidebar) {
    if (mode !== 'results' && this.searchOpen) this.cancelSearch()
    if (mode === 'grid' && this.sidebar !== 'grid') {
      this.beforeGrid = this.sidebar
      this.loupe = false
    }
    this.sidebar = mode
    this.drawer = this.narrow && mode !== 'grid' && mode !== 'none'
    this.requestJump(this.index)
    this.notify()
  }
  layoutMode(mode: Layout) {
    this.layout = mode
    if (this.sidebar === 'grid') this.sidebar = this.beforeGrid
    this.zoom = mode === 'continuous' ? 'width' : 'fit'
    this.requestJump(this.index)
    this.notify()
  }
  setZoom(zoom: Zoom) {
    if (this.sidebar === 'grid') this.sidebar = this.beforeGrid
    this.zoom = typeof zoom === 'number' ? clamp(zoom, 0.02, 20) : zoom
    this.requestJump(this.index, true)
    this.notify()
  }
  zoomBy(multiplier: number) {
    this.setZoom(this.actualScale * multiplier)
  }
  private commit(focus: number, selection?: Selection, stay = false) {
    const old = this.state
    const state = this.kernel!.snapshot()
    if (state.revision === old.revision) return
    this.reviewed = undefined
    this.selections.set(old.revision, this.selection)
    if (this.selections.size > 202) this.selections.delete(this.selections.keys().next().value!)
    if (this.pendingSave !== undefined) {
      this.pendingSave = undefined
      this.status = ''
    }
    this.state = state
    this.selection = selection ?? this.selections.get(state.revision) ?? one(focus)
    this.area = undefined
    this.selectedMark = -1
    this.pick = undefined
    for (const [id, a] of this.assets)
      if (!this.kernel!.retains(id)) {
        release(a)
        this.assets.delete(id)
      }
    if (!stay) this.requestJump(this.index)
    if (this.searchOpen) this.search(this.query, false)
    this.notify()
  }
  editingField?: { widget: Widget; text: string }
  finishField(widget?: Widget) {
    const draft = this.editingField
    if (!draft || (widget && widget !== draft.widget)) return
    this.editingField = undefined
    this.field(draft.widget, draft.text)
  }
  field(widget: Widget, value: string) {
    if (!this.kernel?.formOnly || !this.canSave) return
    try {
      const selection = this.selection
      const focus = this.kernel.field(widget.anchor, widget.key, value === widget.initial ? undefined : value)
      this.commit(focus, selection, true)
    } catch (e) {
      this.fail(e)
    }
  }
  action(action: Action, to = 0, group = this.indices) {
    if (!this.canSave || (!this.canEdit && action !== 'undo' && action !== 'redo')) return
    if (action === 'remove' && group.length === this.pages.length) {
      this.message('请至少保留一页')
      return
    }
    try {
      if (action === 'undo' || action === 'redo') {
        if (action === 'undo' ? !this.state.canUndo : !this.state.canRedo) return
        this.commit(this.kernel!.edit(action))
        return
      }
      const focus =
        group.length > 1 ? this.kernel!.batch(action, group, to) : this.kernel!.edit(action, group[0], to)
      let selection = one(focus)
      if (action === 'right' || action === 'left')
        selection = { ...one(group.includes(this.index) ? this.index : focus), indices: group }
      else if (action === 'move' || action === 'duplicate')
        selection.indices = range(focus, focus + group.length - 1)
      this.commit(focus, selection)
    } catch (e) {
      this.fail(e)
    }
  }
  move(from: number, to: number) {
    const group = this.indices.includes(from) ? this.indices : [from]
    if (!this.pages[from] || !this.pages[to] || group.includes(to)) return
    const boundary = to > from ? to + 1 : to
    const destination = boundary - group.filter((i) => i < boundary).length
    this.action('move', destination, group)
  }
  shiftPages(delta: -1 | 1) {
    const to = delta === -1 ? this.indices[0] - 1 : this.indices.at(-1)! + 2 - this.indices.length
    if (to >= 0 && to + this.indices.length <= this.pages.length) this.action('move', to)
  }
  applyCrop(reset = false) {
    if (!this.canEdit || (!this.area && !reset)) return
    try {
      const f = this.frame(this.active)
      const a = this.area!
      const crop = reset
        ? FULL
        : this.kernel!.map(
            this.active.crop,
            {
              x: a.x / f.width,
              y: 1 - (a.y + a.height) / f.height,
              width: a.width / f.width,
              height: a.height / f.height,
            },
            f.turns,
          )
      this.commit(this.kernel!.crop(this.index, crop))
      this.use('select')
    } catch (e) {
      this.fail(e)
    }
  }
  setStyle(style: Style) {
    if (!this.canEdit) return
    try {
      this.commit(this.kernel!.style(this.index, style), this.selection, true)
    } catch (e) {
      this.fail(e)
    }
  }
  bookmark() {
    if (!this.canEdit) return
    const style = this.active.layer.style
    this.setStyle({ ...style, bookmarked: !style.bookmarked })
    this.message(style.bookmarked ? '已移除书签' : '已添加书签')
  }
  setMarkup(on: boolean) {
    this.markup = on
    this.use('select')
    if (this.sidebar === 'grid') this.toggleSidebar(this.beforeGrid)
  }
  use(tool: Tool) {
    this.loupe = false
    this.tool = tool
    this.area = undefined
    this.selectedMark = -1
    this.highlightOn = false
    if (tool !== 'select') {
      this.pick = undefined
      window.getSelection()?.removeAllRanges()
    }
    this.notify()
  }
  selectMark(position: number) {
    this.selectedMark = position
    if (this.mark) {
      this.markup = true
      this.tool = 'pointer'
      this.stroke = this.mark.color
      this.fill = this.mark.fill
      this.size = this.mark.size
      this.weight = this.mark.weight
      this.traits = this.mark.traits
    }
    this.notify()
  }
  splice(i: number, start: number, count: number, insert: Mark[], select = false) {
    if (!this.canEdit) return
    try {
      this.commit(this.kernel!.splice(i, start, count, insert), one(i), true)
      if (select) this.selectMark(start)
    } catch (e) {
      this.fail(e)
    }
  }
  add(i: number, mark: Mark) {
    this.splice(i, this.pages[i].layer.marks.length, 0, [mark], mark.kind !== 'ink' && !this.highlightOn)
  }
  replace(mark: Mark) {
    if (this.mark) this.splice(this.index, this.selectedMark, 1, [mark], true)
  }
  deleteMark() {
    if (this.mark) this.splice(this.index, this.selectedMark, 1, [])
  }
  editText(index: number, item: Mark, position?: number) {
    this.draft = { index, item, position }
    this.setModal('text')
  }
  highlightText(kind: Kind = this.highlight, color = this.accent) {
    this.highlight = kind
    this.accent = color
    const pick = this.pick
    if (pick?.rects.length && this.canEdit) {
      const marks = pick.rects.map((bounds) => ({
        kind,
        bounds,
        weight: 2,
        size: 14,
        points: [],
        text: '',
        color,
        fill: 0,
        traits: 0,
      }))
      this.splice(pick.index, this.pages[pick.index].layer.marks.length, 0, marks)
      window.getSelection()?.removeAllRanges()
    } else {
      this.tool = 'select'
      this.highlightOn = !this.highlightOn
      this.selectedMark = -1
      this.notify()
    }
  }
  export(type: 'pdf' | 'png' | 'jpeg' | 'webp' = 'pdf', subset = false) {
    if (!this.canSave || (!this.canEdit && (type !== 'pdf' || subset))) return
    this.exportType = type
    this.exportSelection = subset
    this.setModal('export')
  }
  async fullPDF(signal?: AbortSignal) {
    const { revision } = this.state,
      kernel = this.kernel
    signal?.throwIfAborted()
    if (this.reviewed?.revision === revision) return this.reviewed.blob
    const { generate } = await import('./export')
    signal?.throwIfAborted()
    const blob = await generate(this, { name: this.title, type: 'pdf' }, signal)
    signal?.throwIfAborted()
    if (this.kernel !== kernel || this.state.revision !== revision) throw Error('文档已经更改，请重新检查')
    if (blob.size <= 64 * 1024 * 1024) this.reviewed = { revision, blob }
    return blob
  }
  private async deliver(job?: Output) {
    this.finishField()
    if (!this.active || this.busy) return
    if ((job && !this.canSave) || (!job && !this.current?.canPrint)) {
      this.message('当前文档不允许此操作')
      return
    }
    const revision = this.state.revision
    this.busy = job ? '正在导出…' : '正在准备打印…'
    this.notify()
    try {
      const exporter = await import('./export')
      if (!job) {
        await exporter.print(this)
        return
      }
      const blob =
        job.type === 'pdf' && !job.redact && !job.subset
          ? await this.fullPDF()
          : await exporter.generate(this, job)
      if (this.state.revision !== revision) throw Error('文档已经更改，请重新导出')
      exporter.download(blob, job)
      if (!job.redact && !job.subset && job.type === 'pdf' && this.state.dirty) {
        // A browser download has no completion event. Keep the close guard
        // until the user confirms the actual file exists.
        clearTimeout(this.timer)
        this.pendingSave = revision
        this.status = '请检查下载中的 PDF 副本'
      } else this.message('已请求浏览器保存副本')
    } catch (e) {
      this.fail(e)
    } finally {
      this.busy = ''
      this.notify()
    }
  }
  confirmDownload(saved: boolean) {
    const revision = this.pendingSave
    this.pendingSave = undefined
    this.status = ''
    if (saved && revision !== undefined && this.kernel && this.state.revision === revision) {
      try {
        this.kernel.saved(revision)
        this.state = this.kernel.snapshot()
      } catch (e) {
        this.fail(e)
      }
    }
    this.notify()
  }
  print() {
    return this.deliver()
  }
  write(job: Output) {
    return this.deliver(job)
  }
  get outputName() {
    return (
      filename(this.title) +
      (this.exportType === 'pdf'
        ? this.exportSelection
          ? ' - 选中页面'
          : ' - 副本'
        : ' - 第' + (this.index + 1) + '页')
    )
  }
  private cancelSearch() {
    this.queryID++
    clearTimeout(this.searchTimer)
    this.searchOpen = false
    this.searching = false
    this.results = []
    this.query = ''
    if (this.sidebar === 'results') this.sidebar = this.previousSidebar
  }
  closeSearch() {
    this.cancelSearch()
    this.drawer = false
    this.notify()
  }
  find() {
    if (!this.searchOpen) this.previousSidebar = this.sidebar === 'grid' ? this.beforeGrid : this.sidebar
    this.searchOpen = true
    this.focusSearch++
    this.notify()
  }
  search(query: string, jump = true) {
    if (!this.searchOpen) this.find()
    this.query = query
    this.hit = 0
    this.searchedPages = 0
    this.results = []
    clearTimeout(this.searchTimer)
    const key = ++this.queryID
    if (!query.trim()) {
      this.searching = false
      if (this.sidebar === 'results') this.sidebar = this.previousSidebar
      this.notify()
      return
    }
    this.sidebar = 'results'
    this.searching = true
    this.notify()
    this.searchTimer = window.setTimeout(async () => {
      try {
        const found: Hit[] = []
        let shown = false,
          last = performance.now()
        const escaped = query
          .trim()
          .normalize('NFKC')
          .replace(/[.*+?^\x24{}()|[\]\\]/g, '\\$&')
        const rx = new RegExp(
          this.wholeWords
            ? '(?<![\\p{Letter}\\p{Number}])' + escaped + '(?![\\p{Letter}\\p{Number}])'
            : escaped,
          this.caseSensitive ? 'gu' : 'giu',
        )
        for (const [index, p] of this.pages.entries()) {
          if (key !== this.queryID) return
          const a = this.asset(p)
          if (!a.pdf) continue
          const { text } = await textAt(a, p.offset)
          if (key !== this.queryID) return
          for (const m of normalizeRuns(text).matchAll(rx)) {
            if (found.length === 10000) break
            const start = m.index!,
              end = start + m[0].length
            found.push({
              index,
              start,
              end,
              before: text.slice(Math.max(0, start - 24), start),
              match: text.slice(start, end),
              after: text.slice(end, end + 24),
            })
          }
          if (found.length === 10000) break
          const first = found.length > 0 && !shown
          if (first || performance.now() - last >= 85) {
            this.searchedPages = index + 1
            this.results = found.slice()
            if (first && jump && !this.relevance && !this.busy && !this.modal) this.seek(0)
            else this.notify()
            shown ||= found.length > 0
            last = performance.now()
            await new Promise((resolve) => setTimeout(resolve, 0))
          }
        }
        if (key !== this.queryID) return
        if (this.relevance) {
          const counts = new Map<number, number>()
          found.forEach((h) => counts.set(h.index, (counts.get(h.index) ?? 0) + 1))
          found.sort((a, b) => counts.get(b.index)! - counts.get(a.index)!)
        }
        this.results = found
        this.searching = false
        if (found.length && jump && (!shown || this.relevance) && !this.modal && !this.busy) this.seek(0)
        else this.notify()
      } catch (error) {
        if (key === this.queryID) {
          this.searching = false
          this.fail(error)
        }
      }
    }, 125)
  }
  seek(position: number) {
    const n = this.results.length
    if (n === 0) return
    this.hit = (position + n) % n
    this.revealHit++
    this.go(this.results[this.hit].index)
  }
  async directory(mode: Sidebar, stop: AbortSignal): Promise<Location[]> {
    const list: Location[] = []
    const seen = new Set<string>()
    for (const [i, page] of this.pages.entries()) {
      if (stop.aborted) break
      const source = this.asset(page)
      if (mode === 'outline') {
        const key = page.source + '/' + page.offset
        if (seen.has(key)) continue
        seen.add(key)
        for (const ch of source.outline)
          if (ch.page === page.offset) list.push({ index: i, title: ch.label, depth: ch.depth })
      } else if (mode === 'bookmarks') {
        if (page.layer.style.bookmarked) list.push({ index: i, title: '第 ' + (i + 1) + ' 页' })
      } else if (mode === 'annotations') {
        page.layer.marks.forEach((m, j) =>
          list.push({ index: i, title: m.text || names[m.kind], mark: j, rect: m.bounds }),
        )
        const imported = await annotationsAt(source, page.offset)
        for (const mark of imported) {
          if (['Link', 'Widget', 'Popup'].includes(mark.subtype)) continue
          list.push({ index: i, title: mark.contentsObj?.str || annotationNames[mark.subtype] || '标记' })
        }
      }
    }
    return list
  }
}
const annotationNames: Record<string, string> = {
  Highlight: '高亮标记',
  Underline: '下划线',
  StrikeOut: '删除线',
  Text: '备注',
  FreeText: '文字',
  Square: '矩形',
  Circle: '椭圆',
  Line: '线段',
  Ink: '笔迹',
}
