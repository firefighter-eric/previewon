import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { modes, type Workspace, type Location } from './workspace'
import { SideHeader, addMenu, pageMenu } from './Toolbar'
import { Button, pop, context } from './Menu'
import { useSize, useScroll, visible } from './Viewer'
import { Surface } from './Surface'
import { Icon } from './icons'
import { usePageDrag } from './pageDrag'
import { clamp } from './geometry'

type Props = { m: Workspace }
function reveal(node: HTMLElement, top: number, height: number) {
  if (top < node.scrollTop) node.scrollTop = Math.max(0, top - 4)
  else if (top + height > node.scrollTop + node.clientHeight)
    node.scrollTop = top + height - node.clientHeight + 4
}

function Thumbs({ m }: Props) {
  const ref = useRef<HTMLDivElement>(null)
  const drag = usePageDrag(m)
  const { height, width } = useSize(ref)
  const scroll = useScroll(ref)
  const layout = useMemo(() => {
    let y = 0.5
    const rows = m.pages.map((page, i) => {
      const f = m.frame(page),
        scale = Math.min(Math.max(40, width - 42) / f.width, Math.min(270, width * 0.98) / f.height)
      const w = Math.round(f.width * scale),
        h = Math.round(f.height * scale)
      const t = { i, w, h: h + 25, y }
      y += h + 35
      return t
    })
    return { rows, total: y }
  }, [m, m.pages, m.geometryVersion, width])
  useLayoutEffect(() => {
    const t = layout.rows[m.index]
    if (t && height) reveal(ref.current!, t.y, t.h)
  }, [m.index, layout, height])
  return (
    <div
      ref={ref}
      tabIndex={0}
      role="listbox"
      aria-label="缩略图"
      aria-multiselectable="true"
      className="thumbs scroller"
    >
      <div style={{ height: layout.total, position: 'relative' }}>
        {width > 0 &&
          visible(layout.rows, scroll, height, 220).map((t) => {
            const i = t.i,
              page = m.pages[i]
            const on = m.indices.includes(i)
            return (
              <button
                type="button"
                className={'thumb' + (on ? ' selected' : '') + (i === drag.target ? ' drop' : '')}
                role="option"
                aria-label={'第 ' + (i + 1) + ' 页'}
                key={page.id}
                aria-selected={on}
                tabIndex={m.index === i ? 0 : -1}
                style={{ top: t.y, width: t.w + 12, height: t.h }}
                {...drag.events(i)}
                aria-setsize={m.pages.length}
                aria-posinset={i + 1}
                onClick={(e) => m.select(i, e.shiftKey, e.ctrlKey || e.metaKey)}
                onDoubleClick={() => m.toggleSidebar('grid')}
                onContextMenu={(e) => {
                  if (!on) m.select(i)
                  context(e, pageMenu(m))
                }}
              >
                <Surface
                  m={m}
                  index={i}
                  asset={m.asset(page)}
                  page={page}
                  width={t.w}
                  height={t.h - 25}
                  small
                />
                <span className="number">{i + 1}</span>
                {page.layer.style.bookmarked && (
                  <span className="flag">
                    <Icon name="bookmark" size={17} />
                  </span>
                )}
              </button>
            )
          })}
      </div>
    </div>
  )
}

function Directory({ m }: Props) {
  const [list, setList] = useState<Location[]>([])
  const [pending, setPending] = useState(false)
  const ref = useRef<HTMLDivElement>(null)
  const mode = m.sidebar
  useEffect(() => {
    const controller = new AbortController()
    if (mode === 'results') return
    setPending(true)
    void m
      .directory(mode, controller.signal)
      .then((entries) => {
        if (!controller.signal.aborted) {
          setList(entries)
          setPending(false)
        }
      })
      .catch((e) => {
        if (!controller.signal.aborted) {
          setPending(false)
          m.fail(e)
        }
      })
    return () => controller.abort()
  }, [m, mode, m.pages, m.geometryVersion])
  const scroll = useScroll(ref)
  const { height } = useSize(ref)
  const found = mode === 'results'
  const stride = found ? 86 : mode === 'annotations' ? 58 : 34
  const count = found ? m.results.length : list.length
  const status = found ? m.searching : pending
  const index = found
    ? m.hit
    : list.findIndex((el) => el.index === m.index && (el.mark === undefined || m.selectedMark === el.mark))
  useLayoutEffect(() => {
    if (index >= 0) reveal(ref.current!, index * stride, stride)
  }, [index, stride, mode, height, m.revealHit])
  const start = Math.max(0, Math.floor(scroll / stride) - 2)
  const end = Math.min(count, Math.ceil((scroll + height) / stride) + 2)
  return (
    <div className="directory">
      <h2>
        {found
          ? m.searching
            ? m.searchedPages
              ? count + ' 个结果 · ' + m.searchedPages + '/' + m.pages.length
              : '正在搜索…'
            : count + ' 个结果'
          : modes[mode]}
      </h2>
      <div ref={ref} className="scroller list">
        {!count && <p>{status ? '正在读取…' : found ? '未找到匹配项' : '没有' + modes[mode]}</p>}
        <div style={{ position: 'relative', height: count * stride }}>
          {Array.from({ length: Math.max(0, end - start) }, (_, n) => {
            const i = start + n,
              hit = m.results[i],
              entry = list[i],
              page = found ? hit.index : entry.index
            return (
              <button
                type="button"
                key={i}
                className={index === i ? 'selected' : ''}
                style={{
                  top: i * stride,
                  height: stride - 2,
                  paddingLeft: 9 + Math.min(4, entry?.depth ?? 0) * 10,
                }}
                onClick={() => {
                  if (found) {
                    m.seek(i)
                    return
                  }
                  m.go(page)
                  if (entry.mark !== undefined) m.selectMark(entry.mark)
                }}
              >
                {found || mode === 'annotations' ? (
                  <>
                    <b>第 {page + 1} 页</b>
                    <span>
                      {found ? (
                        <>
                          {hit.before.slice(-10)}
                          <mark>{hit.match}</mark>
                          {hit.after}
                        </>
                      ) : (
                        entry.title
                      )}
                    </span>
                  </>
                ) : (
                  <span>{entry.title}</span>
                )}
              </button>
            )
          })}
        </div>
      </div>
    </div>
  )
}
export function Sidebar({ m }: Props) {
  return (
    <>
      {m.narrow && (
        <button
          type="button"
          aria-label="收起边栏"
          className="scrim"
          onClick={() => {
            m.drawer = false
            m.notify()
          }}
        />
      )}
      <aside
        aria-label="边栏"
        className="side"
        style={{ width: m.narrow ? Math.min(244, innerWidth * 0.75) : m.sideWidth }}
      >
        <SideHeader m={m} />
        {m.sidebar === 'thumbs' ? <Thumbs m={m} /> : <Directory key={m.sidebar} m={m} />}
        <footer>
          <Button icon="add" label="添加页面" size={17} action={(e) => pop(e, addMenu(m))} />
        </footer>
        {!m.narrow && (
          <div
            className="resize"
            role="separator"
            aria-label="调整边栏宽度"
            aria-orientation="vertical"
            onDoubleClick={() => {
              m.sideWidth = 184
              m.notify()
            }}
            onPointerDown={(e) => {
              e.currentTarget.setPointerCapture(e.pointerId)
            }}
            onPointerMove={(e) => {
              if (e.currentTarget.hasPointerCapture(e.pointerId)) {
                m.sideWidth = clamp(e.clientX, 148, Math.min(376, innerWidth * 0.34))
                m.notify()
              }
            }}
          />
        )}
      </aside>
    </>
  )
}
