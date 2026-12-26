import { useLayoutEffect, useState, type KeyboardEvent } from 'react'
import { fieldValue, type Widget } from './forms'
import { type Workspace } from './workspace'
import { inView } from './marks'
import { clamp, type Frame } from './geometry'

function Entry({
  m,
  w,
  f,
  scale,
  small,
}: {
  m: Workspace
  w: Widget
  f: Frame
  scale: number
  small: boolean
}) {
  const value = fieldValue(m.pages, w)
  const [draft, setDraft] = useState(value)
  useLayoutEffect(() => setDraft(value), [value])
  useLayoutEffect(() => {
    if (small) return
    return () => m.finishField(w)
  }, [m, small, w])
  function change(text: string) {
    if (text.length > 2048) {
      const { read } = new TextEncoder().encodeInto(text, new Uint8Array(8192))
      if (read !== undefined && read < text.length) {
        text = text.slice(0, read)
        m.message('这个字段的文字已到 8 KB 上限')
      }
    }
    m.editingField = text === value ? undefined : { widget: w, text }
    setDraft(text)
  }
  const r = inView(w.rect, f)
  const checkbox = w.type === 'checkbox' || w.type === 'radiobutton'
  if ((small || !m.filling) && value === w.initial) return null
  const properties = {
    'aria-label': w.label,
    title: w.label,
    onFocus: () => {
      if (m.index !== w.page) m.onScroll(w.page)
    },
    className: 'widget',
  }
  const key = (e: KeyboardEvent) => {
    if (e.key === 'Enter' && (!w.multiline || e.metaKey || e.ctrlKey)) {
      e.preventDefault()
      ;(e.target as HTMLElement).blur()
    }
    if (e.key === 'Escape') {
      e.stopPropagation()
      change(value)
    }
  }
  const common = {
    ...properties,
    value: draft,
    onKeyDown: key,
    maxLength: Math.min(8192, w.limit || 8192),
    autoComplete: 'off',
    spellCheck: false,
    onBlur: () => m.finishField(w),
  }
  const option = w.choices.find((ch) => ch.exportValue === value)
  return (
    <div
      className={'field' + (checkbox ? ' check' : '') + (m.filling && !small ? ' enabled' : '')}
      style={{
        left: r.x * scale,
        top: r.y * scale,
        width: r.width * scale,
        height: r.height * scale,
        fontSize: clamp(w.multiline ? 12 : r.height * 0.64, 5, 16) * scale,
      }}
    >
      {small || !m.filling ? (
        <span>{checkbox ? (w.on === value ? '✓' : '') : (option?.displayValue ?? value)}</span>
      ) : checkbox ? (
        <input
          {...properties}
          type={w.type === 'checkbox' ? 'checkbox' : 'radio'}
          name={'po-' + w.key}
          checked={value === w.on}
          onChange={(e) => m.field(w, e.target.checked ? w.on : 'Off')}
        />
      ) : w.type !== 'text' ? (
        <select {...properties} value={value} onChange={(e) => m.field(w, e.target.value)}>
          {!option && <option value={value}>{value}</option>}
          {w.choices.map((opt, i) => (
            <option key={i} value={opt.exportValue}>
              {opt.displayValue}
            </option>
          ))}
        </select>
      ) : w.multiline ? (
        <textarea {...common} onChange={(e) => change(e.target.value)} />
      ) : (
        <input {...common} type="text" onChange={(e) => change(e.target.value)} />
      )}
    </div>
  )
}
export function Fields({
  m,
  index,
  width,
  small,
}: {
  m: Workspace
  index: number
  width: number
  small: boolean
}) {
  const p = m.pages[index],
    f = m.frame(p)
  const widgets = m.asset(p).form?.byPage.get(p.offset)
  return widgets?.map((w) => <Entry key={w.id} w={w} m={m} f={f} scale={width / f.width} small={small} />)
}
