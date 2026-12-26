import type { PDFDocumentProxy } from 'pdfjs-dist'
import type { Page, Rect } from './geometry'
import type { Asset } from './documents'

type FieldType = 'text' | 'checkbox' | 'radiobutton' | 'combobox' | 'listbox'
interface Choice {
  exportValue: string
  displayValue: string
}
interface RawWidget {
  kidIds?: string[]
  id: string
  name: string
  type: FieldType
  value?: string | null
  exportValues?: string
  page: number
  editable: boolean
  hidden?: boolean
  password?: boolean
  actions?: unknown
  multipleSelection?: boolean
  rect: number[]
  rotation: number
  charLimit?: number
  multiline?: boolean
  items?: Choice[]
}
export interface Widget {
  id: string
  page: number
  label: string
  type: FieldType
  rect: Rect
  key: number
  anchor: number
  initial: string
  on: string
  limit?: number
  multiline: boolean
  choices: Choice[]
}
export interface Form {
  byPage: Map<number, Widget[]>
  fields: Map<number, Widget[]>
}

export async function simpleForm(
  pdf: PDFDocumentProxy,
  fields: Record<string, Object[]>,
): Promise<Form | undefined> {
  if (
    Object.keys(fields).length > 2048 ||
    (await pdf.hasJSActions()) ||
    (await pdf.getCalculationOrderIds())?.length
  )
    return
  const form: Form = { byPage: new Map(), fields: new Map() }
  const scans = new Map<number, Promise<number[]>>()
  let count = 0,
    key = 0
  for (const [name, widgets] of Object.entries(fields)) {
    if (!Array.isArray(widgets)) return
    const group: Widget[] = []
    key++
    for (const raw of widgets as RawWidget[]) {
      // An AcroForm parent can carry a field name and children but no widget.
      if (raw && !raw.type && !raw.actions && Array.isArray(raw.kidIds) && raw.kidIds.length) continue
      if (
        !raw ||
        raw.password ||
        raw.actions ||
        raw.multipleSelection ||
        raw.rotation ||
        !['text', 'checkbox', 'radiobutton', 'combobox', 'listbox'].includes(raw.type)
      )
        return
      if (!raw.editable || raw.hidden) continue
      if (
        ++count > 4096 ||
        !raw.id ||
        !Number.isInteger(raw.page) ||
        raw.page < 0 ||
        raw.page >= pdf.numPages ||
        raw.rect?.length !== 4 ||
        !raw.rect.every(Number.isFinite)
      )
        return
      if (!scans.has(raw.page))
        scans.set(
          raw.page,
          pdf.getPage(raw.page + 1).then((page) => page.view),
        )
      const [l, b, r, t] = await scans.get(raw.page)!
      const [x, y, u, v] = raw.rect
      if (x < l || y < b || u > r || v > t || x >= u || y >= v) return
      const rect = {
        x: (x - l) / (r - l),
        y: (y - b) / (t - b),
        width: (u - x) / (r - l),
        height: (v - y) / (t - b),
      }
      const label = String(raw.name || name).slice(0, 170)
      const w: Widget = {
        id: raw.id,
        page: raw.page,
        key,
        anchor: group[0]?.page ?? raw.page,
        type: raw.type,
        label,
        rect,
        initial: String(raw.value ?? ''),
        on: raw.exportValues || 'Yes',
        limit: raw.charLimit || undefined,
        multiline: !!raw.multiline,
        choices: raw.items ?? [],
      }
      if (group.length && group[0].type !== w.type) return
      group.push(w)
      const list = form.byPage.get(w.page) ?? []
      list.push(w)
      form.byPage.set(w.page, list)
    }
    if (group.length) {
      const initial =
        group.find((w) => w.type === 'radiobutton' && w.initial === w.on)?.initial ?? group[0].initial
      for (const item of group) item.initial = initial
      form.fields.set(key, group)
    }
  }
  if (form.fields.size) return form
}

export function fieldValue(pages: Page[], widget: Widget) {
  return pages[widget.anchor].layer.fields?.get(widget.key) ?? widget.initial
}
export function storageValue(w: Widget, value: string) {
  switch (w.type) {
    case 'checkbox':
    case 'radiobutton':
      return value === w.on
    case 'combobox':
    case 'listbox':
      return value ? [value] : []
    default:
      return value
  }
}

export async function saveForm(a: Asset, pages: Page[]) {
  if (!a.pdf || !a.form) throw Error('当前文档不是可填写的表单')
  const pdf = a.pdf
  const changes = new Map<string, string>()
  for (const group of a.form.fields.values()) {
    for (const w of group) {
      const value = fieldValue(pages, w)
      if (value !== w.initial) {
        pdf.annotationStorage.setValue(w.id, { value: storageValue(w, value) })
        changes.set(w.id, value)
      } else pdf.annotationStorage.remove(w.id)
    }
  }
  if (!changes.size) return a.file
  try {
    const data = await pdf.saveDocument()
    const { decode, release } = await import('./documents')
    const copy = new File([new Uint8Array(data)], 'form.pdf', { type: 'application/pdf' })
    const check = await decode(copy, 1, async () => null)
    try {
      if (check.count !== a.count || !check.form || check.form.fields.size !== a.form.fields.size)
        throw Error('写入后无法重新读取相同的表单结构')
      for (const group of check.form.fields.values())
        for (const w of group) {
          if (!changes.has(w.id)) continue
          const entered = changes.get(w.id)!
          if (w.initial.replace(/\r\n?/g, '\n') !== entered.replace(/\r\n?/g, '\n'))
            throw Error('字段“' + w.label + '”未能正确保存')
          changes.delete(w.id)
        }
      if (changes.size) throw Error('有字段无法重新读取')
    } finally {
      release(check)
    }
    return copy
  } finally {
    for (const group of a.form.fields.values()) for (const w of group) pdf.annotationStorage.remove(w.id)
  }
}
