import { useLayoutEffect, useRef, useState, type ReactNode, type MouseEvent } from 'react'
import { createPortal } from 'react-dom'
import { Icon } from './icons'
export type Item = {
  label: string
  run: () => void
  disabled?: boolean
  icon?: string
  key?: string
  on?: boolean
  color?: string
  danger?: boolean
} | null
interface Where {
  x: number
  y: number
  top: number
  align?: 'left' | 'right'
}
export type MenuData = { where: Where; items: Item[] }
let menu: ((data?: MenuData) => void) | undefined
export function pop(e: MouseEvent, items: Item[], align: 'left' | 'right' = 'left') {
  const box = e.currentTarget.getBoundingClientRect()
  e.stopPropagation()
  menu?.({
    where: { x: align === 'left' ? box.left : box.right, y: box.bottom + 5, top: box.top, align },
    items,
  })
}
export function context(e: MouseEvent, items: Item[]) {
  e.stopPropagation()
  e.preventDefault()
  menu?.({ where: { x: e.clientX, y: e.clientY, top: e.clientY }, items })
}
export function MenuHost() {
  const [data, show] = useState<MenuData>()
  const ref = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    menu = show
    return () => {
      menu = undefined
    }
  }, [])
  useLayoutEffect(() => {
    const node = ref.current
    if (!data || !node) return
    const where = data.where
    const x = where.x - (where.align === 'right' ? node.offsetWidth : 0)
    const y = where.y + node.offsetHeight > innerHeight ? where.top - node.offsetHeight - 5 : where.y
    node.style.left = Math.max(6, Math.min(x, innerWidth - node.offsetWidth - 6)) + 'px'
    node.style.top = Math.max(6, Math.min(y, innerHeight - node.offsetHeight - 6)) + 'px'
    const before = document.activeElement
    const outside = (e: PointerEvent) => {
      if (!node.contains(e.target as Node)) show(undefined)
    }
    const hide = () => show(undefined)
    const keys = (e: KeyboardEvent) => {
      if (['ArrowDown', 'ArrowUp', 'Home', 'End', 'Escape', 'Tab'].includes(e.key)) {
        e.stopImmediatePropagation()
        e.preventDefault()
        if (e.key === 'Escape' || e.key === 'Tab') {
          hide()
          if (before instanceof HTMLElement) before.focus()
          return
        }
        const buttons = Array.from(node.querySelectorAll('button:not([disabled])')) as HTMLButtonElement[]
        const i = buttons.findIndex((b) => b === document.activeElement),
          n = buttons.length
        const next =
          e.key === 'Home'
            ? 0
            : e.key === 'End'
              ? n - 1
              : i === -1
                ? e.key === 'ArrowUp'
                  ? n - 1
                  : 0
                : (i + (e.key === 'ArrowUp' ? -1 : 1) + n) % n
        buttons[next]?.focus()
      }
    }
    node.focus({ preventScroll: true })
    window.addEventListener('pointerdown', outside, true)
    window.addEventListener('keydown', keys, true)
    window.addEventListener('resize', hide)
    window.addEventListener('blur', hide)
    return () => {
      window.removeEventListener('pointerdown', outside, true)
      window.removeEventListener('keydown', keys, true)
      window.removeEventListener('resize', hide)
      window.removeEventListener('blur', hide)
    }
  }, [data])
  if (!data) return null
  return createPortal(
    <div ref={ref} className="menu" role="menu" tabIndex={-1}>
      {data.items.map((it, i) =>
        it ? (
          <button
            type="button"
            key={i}
            role="menuitem"
            disabled={it.disabled}
            className={it.danger ? 'destructive' : ''}
            onClick={() => {
              show(undefined)
              it.run()
            }}
          >
            <span className="menu-icon">
              {it.color ? (
                <i className="color" style={{ background: it.color }} />
              ) : it.on ? (
                <Icon name="check" size={14} />
              ) : it.icon ? (
                <Icon name={it.icon} size={16} />
              ) : null}
            </span>
            <span>{it.label}</span>
            {it.key && <kbd>{it.key}</kbd>}
          </button>
        ) : (
          <hr key={i} />
        ),
      )}
    </div>,
    document.body,
  )
}
export function Button({
  label,
  action,
  icon,
  disabled = false,
  active = false,
  cls = '',
  children,
  size,
}: {
  label: string
  action: (e: MouseEvent<HTMLButtonElement>) => void
  icon?: string
  disabled?: boolean
  active?: boolean
  cls?: string
  children?: ReactNode
  size?: number
}) {
  return (
    <button
      type="button"
      title={label}
      aria-label={label}
      aria-pressed={active || undefined}
      disabled={disabled}
      className={'tool ' + cls + (active ? ' active' : '')}
      onMouseDown={(e) => e.preventDefault()}
      onClick={action}
    >
      {icon && <Icon name={icon} size={size} />}
      {children}
    </button>
  )
}
