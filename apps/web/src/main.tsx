import { useEffect, useSyncExternalStore } from 'react'
import { Workspace } from './workspace'
import { accept } from './documents'
import { MenuHost } from './Menu'
import { Toolbar } from './Toolbar'
import { Sidebar } from './Sidebar'
import { Viewer } from './Viewer'
import { SlideShow } from './ReadingTools'
import { Dialogs } from './Dialogs'
import { nudge } from './Drawing'
import { Icon } from './icons'
import './styles.css'

function keyAction(m: Workspace, e: KeyboardEvent) {
  if (
    m.presenting ||
    e.defaultPrevented ||
    e.isComposing ||
    m.modal ||
    m.busy ||
    document.querySelector('[role=menu]')
  )
    return
  const cmd = e.metaKey || e.ctrlKey
  const shift = e.shiftKey
  const key = e.key.toLowerCase()
  const el = e.target as HTMLElement
  const leavingField = !!el.closest('.widget') && cmd && ['s', 'p', 'f', 'o'].includes(key)
  if (leavingField) el.blur()
  let run: (() => void) | undefined
  if (cmd && key === 'o') run = () => m.choose(shift && !!m.active)
  else if (!m.active || m.minimized) return
  else if (cmd && key === 'f') run = () => (shift ? m.present() : m.find())
  else if (cmd && key === 'g') run = () => (e.altKey ? m.setModal('goto') : m.seek(m.hit + (shift ? -1 : 1)))
  else if (
    !leavingField &&
    !(cmd && ['s', 'p'].includes(key)) &&
    el.closest('input,textarea,select,[contenteditable=true]')
  )
    return
  else if (cmd) {
    switch (key) {
      case 's':
        run = () => (m.image && !shift ? m.export('png') : m.export('pdf', shift))
        break
      case 'z':
        run = () => m.action(shift ? 'redo' : 'undo')
        break
      case 'y':
        run = () => m.action('redo')
        break
      case 'p':
        run = () => void m.print()
        break
      case 'a':
        if (shift && m.canEdit) run = () => m.setMarkup(!m.markup)
        else if (el.closest('.side,.overview')) run = () => m.selectAll()
        break
      case 'd':
        run = () => (e.altKey ? m.action('duplicate') : m.bookmark())
        break
      case 'i':
        run = () => m.setModal('inspector')
        break
      case 'r':
        run = () => m.action('right')
        break
      case 'l':
        run = () => m.action('left')
        break
      case 'k':
        run = () => m.applyCrop(shift)
        break
      case '+':
      case '=':
        run = () => m.zoomBy(1.25)
        break
      case '-':
        run = () => m.zoomBy(0.8)
        break
      case '1':
        run = () => m.setZoom(1)
        break
      case '0':
        run = () => m.setZoom('fit')
        break
      case '[':
      case ']':
        run = () => (e.altKey ? m.shiftPages(key === ']' ? 1 : -1) : m.travel(key === ']'))
        break
      case 'arrowup':
        run = () => m.go(0)
        break
      case 'arrowdown':
        run = () => m.go(m.pages.length - 1)
        break
      case 'e': {
        const s = window.getSelection()?.toString()
        if (s) run = () => m.search(s)
        break
      }
    }
  } else if (key === '§' || key === '`') run = () => m.toggleLoupe()
  else if (key === 'escape') {
    run = () => {
      if (m.loupe) m.toggleLoupe()
      else if (m.drawer) {
        m.drawer = false
        m.notify()
      } else if (m.searchOpen) m.closeSearch()
      else if (m.sidebar === 'grid') m.go(m.index)
      else if (m.mark || m.area || m.tool !== 'select' || m.highlightOn) m.use('select')
      else if (m.markup) m.setMarkup(false)
    }
  } else if (key === 'delete' || key === 'backspace') {
    if (m.mark) run = () => m.deleteMark()
    else if (el.closest('.thumbs,.overview')) run = () => m.action('remove')
  } else if (key === 'enter' && m.sidebar === 'grid') run = () => m.go(m.index)
  else if (key === 'home') run = () => m.go(0)
  else if (key === 'end') run = () => m.go(m.pages.length - 1)
  else if (key.startsWith('arrow') || key === 'pageup' || key === 'pagedown') {
    const x = key === 'arrowleft' ? -1 : key === 'arrowright' ? 1 : 0,
      y = key === 'arrowup' ? -1 : key === 'arrowdown' ? 1 : 0
    if ((x || y) && (m.mark || m.area)) {
      const step = (shift ? 10 : 1) / m.actualScale
      run = () => nudge(m, x * step, y * step)
    } else if (e.altKey && x) run = () => m.travel(x > 0)
    else if (
      key.startsWith('page') ||
      x ||
      el.closest('.side') ||
      m.sidebar === 'grid' ||
      m.layout !== 'continuous'
    ) {
      const step = x || y || (key === 'pageup' ? -1 : 1)
      const index = m.index + step * (m.layout === 'pair' && !el.closest('.side') ? 2 : 1)
      run = () => {
        if (m.sidebar === 'grid' || el.closest('.side')) m.select(index, shift)
        else m.go(index)
      }
    }
  } else if (key === '?') run = () => m.setModal('shortcuts')
  if (run) {
    e.preventDefault()
    run()
  }
}

function Empty({ m }: { m: Workspace }) {
  return (
    <main className="empty">
      <img src="./icon.png" alt="" width={80} height={80} />
      <h1>{m.minimized ? m.title : 'PreviewOn'}</h1>
      {m.minimized ? (
        <button
          type="button"
          className="primary"
          onClick={() => {
            m.minimized = false
            m.notify()
          }}
        >
          恢复窗口
        </button>
      ) : (
        <>
          <p>将 PDF 或图片拖到这里</p>
          <button type="button" className="primary" onClick={() => m.choose()}>
            打开文件…
          </button>
          <button type="button" className="link" onClick={() => void m.sample()}>
            打开示例文档
          </button>
        </>
      )}
    </main>
  )
}

export function App({ m }: { m: Workspace }) {
  useSyncExternalStore(m.subscribe, m.version)
  useEffect(() => {
    const key = (e: KeyboardEvent) => keyAction(m, e)
    const resize = () => {
      const narrow = innerWidth < 760
      if (m.narrow !== narrow) {
        m.narrow = narrow
        m.drawer = false
      }
      if (!narrow) m.sideWidth = Math.min(m.sideWidth, innerWidth * 0.34)
      m.notify()
    }
    const close = (e: BeforeUnloadEvent) => {
      if (m.state.dirty || m.editingField) {
        e.preventDefault()
        e.returnValue = true
      }
    }
    const paste = (e: ClipboardEvent) => {
      if (
        m.presenting ||
        m.modal ||
        m.busy ||
        (e.target as HTMLElement).closest('textarea,input,[contenteditable=true]')
      )
        return
      const files = Array.from(e.clipboardData?.files ?? [])
      if (files.length) {
        e.preventDefault()
        void m.load(files)
      }
    }
    window.addEventListener('keydown', key)
    window.addEventListener('resize', resize)
    window.addEventListener('beforeunload', close)
    window.addEventListener('paste', paste)
    return () => {
      window.removeEventListener('keydown', key)
      window.removeEventListener('resize', resize)
      window.removeEventListener('beforeunload', close)
      window.removeEventListener('paste', paste)
    }
  }, [m])
  useEffect(() => {
    document.title = m.active ? m.title + ' — PreviewOn' : 'PreviewOn'
  }, [m.title, !!m.active])
  const loading = !!m.busy || (!m.active && m.epoch === 0 && !m.error)
  return (
    <div
      className="app"
      onPointerDownCapture={(e) => {
        const field = document.activeElement
        if (field instanceof HTMLElement && field.matches('.widget') && !field.contains(e.target as Node))
          field.blur()
      }}
      onDragOver={(e) => {
        if (e.dataTransfer.types.includes('Files')) {
          e.preventDefault()
          e.dataTransfer.dropEffect = 'copy'
          e.currentTarget.classList.add('dragging')
        }
      }}
      onDragLeave={(e) => {
        if (!e.currentTarget.contains(e.relatedTarget as Node | null))
          e.currentTarget.classList.remove('dragging')
      }}
      onDrop={(e) => {
        e.preventDefault()
        e.currentTarget.classList.remove('dragging')
        if (m.modal || m.busy || m.presenting) return
        const insert = !!m.active && !!(e.target as Element).closest('.side')
        void m.load(Array.from(e.dataTransfer.files), insert)
      }}
    >
      <input
        ref={(node) => {
          m.opener = node ?? undefined
        }}
        hidden
        multiple
        type="file"
        aria-label="打开 PDF 或图片"
        accept={accept}
        onChange={(e) => {
          const files = Array.from(e.currentTarget.files ?? [])
          void m.load(files, m.insertMode)
        }}
      />
      {m.presenting && m.active ? (
        <SlideShow m={m} />
      ) : m.active && !m.minimized ? (
        <>
          {m.visibleSidebar && <Sidebar key={m.epoch} m={m} />}
          <div className="content">
            <Toolbar m={m} />
            <Viewer key={m.epoch} m={m} />
          </div>
        </>
      ) : loading ? null : (
        <Empty m={m} />
      )}
      <MenuHost />
      <div
        aria-live="polite"
        className={'toast' + (m.status ? ' show' : '') + (m.pendingSave !== undefined ? ' confirm' : '')}
      >
        {m.status}
        {m.pendingSave !== undefined && (
          <>
            <button type="button" className="link" onClick={() => m.confirmDownload(true)}>
              已保存
            </button>
            <button
              type="button"
              className="link"
              aria-label="保留未保存状态"
              title="保留未保存状态"
              onClick={() => m.confirmDownload(false)}
            >
              <Icon name="close" size={14} />
            </button>
          </>
        )}
      </div>
      {loading && !m.modal && (
        <div className="busy" role="status">
          <div>
            <i />
            {m.busy || '正在打开…'}
          </div>
        </div>
      )}
      {m.modal && <Dialogs key={m.modal} m={m} />}
      <div className="drop-target">
        <Icon name="folder" size={46} />
        松开以打开文件
      </div>
    </div>
  )
}
