import { useEffect, useRef, type MouseEvent } from 'react'
import { Icon } from './icons'
import { Button, pop, type Item } from './Menu'
import { modes, type Sidebar, type Workspace } from './workspace'
import { MarkupBar } from './MarkupBar'
import { hex } from './geometry'
type Props = { m: Workspace }
export const colors = [
  ['黄色', 0xffdc25],
  ['绿色', 0x75df62],
  ['蓝色', 0x53bdff],
  ['粉色', 0xff82bc],
  ['紫色', 0xc999ff],
] as const

export function zoomOptions(m: Workspace): Item[] {
  return [
    { label: '自动缩放', on: m.zoom === 'fit' || m.zoom === 'auto', run: () => m.setZoom('fit') },
    { label: '适合宽度', on: m.zoom === 'width', run: () => m.setZoom('width') },
    { label: '实际大小', on: m.zoom === 1, run: () => m.setZoom(1), key: '⌘1' },
    { label: '自定缩放比例…', run: () => m.setModal('zoom') },
    null,
    ...[50, 75, 100, 125, 150, 200, 400].map((n) => ({
      label: n + '%',
      on: m.zoom === n / 100,
      run: () => m.setZoom(n / 100),
    })),
  ]
}
export function modesMenu(m: Workspace): Item[] {
  return [
    ...(['none', 'thumbs', 'outline', 'annotations', 'bookmarks', 'grid'] as Sidebar[]).map((k) => ({
      label: k === 'none' && m.sidebar === 'none' ? '显示边栏' : modes[k],
      on: k === m.sidebar,
      run: () => m.toggleSidebar(k === 'none' && m.sidebar === 'none' ? 'thumbs' : k),
    })),
    null,
    { label: '连续滚动', on: m.layout === 'continuous', run: () => m.layoutMode('continuous') },
    { label: '单页', on: m.layout === 'single', run: () => m.layoutMode('single') },
    { label: '双页', on: m.layout === 'pair', run: () => m.layoutMode('pair') },
    null,
    { label: '缩放到所选', run: () => m.zoomRegion(), disabled: !m.selectedRegion },
    { label: m.loupe ? '隐藏放大镜' : '显示放大镜', on: m.loupe, key: '§', run: () => m.toggleLoupe() },
    { label: '播放幻灯片', key: '⇧⌘F', run: () => m.present() },
    null,
    { label: '前往页面…', key: '⌥⌘G', run: () => m.setModal('goto') },
    {
      label: m.active.layer.style.bookmarked ? '移除书签' : '添加书签',
      key: '⌘D',
      run: () => m.bookmark(),
      disabled: !m.canEdit,
    },
  ]
}

export function addMenu(m: Workspace): Item[] {
  return [
    { label: '从文件插入页面…', run: () => m.choose(true), disabled: !m.canEdit },
    { label: '插入空白页', run: () => m.insertBlank(), disabled: !m.canEdit },
    { label: '创建页面副本', run: () => m.action('duplicate'), disabled: !m.canEdit },
    null,
    { label: '打开其他文件…', run: () => m.choose() },
  ]
}
export function pageMenu(m: Workspace): Item[] {
  return [
    { label: '向左旋转', icon: 'rotate', run: () => m.action('left') },
    { label: '向右旋转', run: () => m.action('right') },
    {
      label: m.active.layer.style.bookmarked ? '移除书签' : '添加书签',
      icon: 'bookmark',
      run: () => m.bookmark(),
    },
    null,
    { label: '裁剪到所选', key: '⌘K', run: () => m.applyCrop(), disabled: !m.area },
    {
      label: '恢复完整页面',
      key: '⇧⌘K',
      run: () => m.applyCrop(true),
      disabled: m.active.crop.width === 1 && m.active.crop.height === 1,
    },
    null,
    ...addMenu(m).slice(0, 3),
    { label: '将选中页面导出为 PDF…', run: () => m.export('pdf', true) },
    { label: '将所选页面前移', run: () => m.shiftPages(-1), disabled: !m.indices[0] },
    {
      label: '将所选页面后移',
      run: () => m.shiftPages(1),
      disabled: m.indices.at(-1) === m.pages.length - 1,
    },
    { label: '选择所有页面', run: () => m.selectAll() },
    null,
    {
      label: '删除所选页面',
      run: () => m.action('remove'),
      danger: true,
      disabled: m.pages.length <= m.indices.length,
    },
  ].map((item) => (item ? { ...item, disabled: !m.canEdit || item.disabled } : null))
}
export function shareMenu(m: Workspace): Item[] {
  return [
    { label: '导出 PDF 副本…', key: '⌘S', icon: 'download', run: () => m.export(), disabled: !m.canSave },
    { label: '导出选中页面…', key: '⇧⌘S', run: () => m.export('pdf', true), disabled: !m.canEdit },
    { label: '导出为图片…', run: () => m.export('png'), disabled: !m.canEdit },
    { label: '导出前检查…', run: () => m.setModal('review'), disabled: !m.canEdit },
    null,
    { label: '打印…', key: '⌘P', icon: 'print', run: () => void m.print(), disabled: !m.current?.canPrint },
  ]
}
export function fileMenu(m: Workspace): Item[] {
  return [
    { label: '打开…', icon: 'folder', key: '⌘O', run: () => m.choose() },
    { label: '插入文件…', key: '⇧⌘O', disabled: !m.canEdit, run: () => m.choose(true) },
    { label: '重新命名…', run: () => m.setModal('rename') },
    null,
    { label: '撤销', icon: 'undo', key: '⌘Z', run: () => m.action('undo'), disabled: !m.state.canUndo },
    { label: '重做', icon: 'redo', key: '⇧⌘Z', run: () => m.action('redo'), disabled: !m.state.canRedo },
    null,
    ...shareMenu(m),
    null,
    { label: '键盘快捷键', run: () => m.setModal('shortcuts') },
    { label: '关闭文档', run: () => void m.close() },
  ]
}
export function highlightMenu(m: Workspace): Item[] {
  return [
    ...colors.map(([name, color]) => ({
      label: name,
      color: hex(color),
      run: () => {
        m.highlightOn = false
        m.highlightText('highlight', color)
      },
    })),
    null,
    {
      label: '下划线',
      on: m.highlight === 'underline',
      run: () => {
        m.highlightOn = false
        m.highlightText('underline', 0xe12b2b)
      },
    },
    {
      label: '删除线',
      on: m.highlight === 'strikeOut',
      run: () => {
        m.highlightOn = false
        m.highlightText('strikeOut', 0xe12b2b)
      },
    },
  ]
}
function sidebarToggle(e: MouseEvent, m: Workspace) {
  if (m.narrow) {
    if (m.drawer) {
      m.drawer = false
      m.notify()
    } else m.toggleSidebar(m.sidebar === 'none' || m.sidebar === 'grid' ? 'thumbs' : m.sidebar)
  } else pop(e, modesMenu(m))
}
function ViewButton({ m }: Props) {
  return (
    <Button cls="glass view-button" icon="sidebar" size={22} label="显示" action={(e) => sidebarToggle(e, m)}>
      <Icon name="down" size={12} />
    </Button>
  )
}
export function WindowButtons({ m }: Props) {
  return (
    <div className="traffic">
      <button aria-label="关闭文档" title="关闭文档" onClick={() => void m.close()}>
        <Icon name="close" size={9} />
      </button>
      <button
        aria-label="最小化"
        title="最小化"
        onClick={() => {
          m.minimized = true
          m.notify()
        }}
      >
        <Icon name="minus" size={19} />
      </button>
      <button
        aria-label="全屏幕"
        title="全屏幕"
        onClick={() => {
          if (!document.fullscreenEnabled) {
            m.message('当前浏览器不支持全屏幕')
            return
          }
          void (
            document.fullscreenElement
              ? document.exitFullscreen()
              : document.documentElement.requestFullscreen()
          ).catch(() => m.message('无法切换全屏幕'))
        }}
      >
        <Icon name="arrow" size={8} />
      </button>
    </div>
  )
}
export function SideHeader({ m }: Props) {
  return (
    <div className="side-title">
      {m.narrow ? (
        <button className="link" onClick={(e) => pop(e, modesMenu(m))}>
          {modes[m.sidebar]} <Icon name="down" size={12} />
        </button>
      ) : (
        <WindowButtons m={m} />
      )}
      <ViewButton m={m} />
    </div>
  )
}
function Search({ m }: Props) {
  const ref = useRef<HTMLInputElement>(null)
  useEffect(() => {
    if (m.focusSearch && m.searchOpen) {
      ref.current?.focus()
      ref.current?.select()
    } else if (!m.searchOpen) {
      ref.current?.blur()
    }
  }, [m.focusSearch, m.searchOpen])
  const toggle = (key: 'caseSensitive' | 'wholeWords' | 'relevance') => {
    m[key] = !m[key]
    m.search(m.query)
  }
  return (
    <div className={'finder glass ' + (m.searchOpen ? 'open' : '')}>
      <Button
        label="搜索选项"
        action={(e) =>
          pop(
            e,
            [
              { label: '区分大小写', on: m.caseSensitive, run: () => toggle('caseSensitive') },
              { label: '完整词语', on: m.wholeWords, run: () => toggle('wholeWords') },
              { label: '按匹配次数排序', on: m.relevance, run: () => toggle('relevance') },
            ],
            'right',
          )
        }
      >
        <Icon name="search" size={15} />
        <Icon name="down" size={10} />
      </Button>
      <input
        ref={ref}
        type="text"
        aria-label="搜索"
        autoComplete="off"
        placeholder="搜索"
        value={m.query}
        onFocus={() => {
          if (!m.searchOpen) m.find()
        }}
        onChange={(e) => m.search(e.target.value)}
        onKeyDown={(e) => {
          if (e.nativeEvent.isComposing) return
          if (e.key === 'Enter') {
            e.preventDefault()
            m.seek(m.hit + (e.shiftKey ? -1 : 1))
          }
          if (e.key === 'Escape') {
            e.stopPropagation()
            m.closeSearch()
            ref.current?.blur()
          }
        }}
      />
      {m.searchOpen && (
        <>
          {m.query && (
            <button className="result-count" title="显示搜索结果" onClick={() => m.toggleSidebar('results')}>
              {m.searching ? '…' : m.results.length ? m.hit + 1 + '/' + m.results.length : '无结果'}
            </button>
          )}
          <Button
            label="上一处"
            icon="up"
            size={12}
            disabled={!m.results.length}
            action={() => m.seek(m.hit - 1)}
          />
          <Button
            label="下一处"
            icon="down"
            size={12}
            disabled={!m.results.length}
            action={() => m.seek(m.hit + 1)}
          />
          <Button label="结束搜索" icon="close" size={13} action={() => m.closeSearch()} />
        </>
      )}
    </div>
  )
}

export function Toolbar({ m }: Props) {
  const flip = (horizontal: boolean) => {
    const style = m.active.layer.style
    const key = horizontal !== (m.frame(m.active).turns % 2 === 1) ? 'flipX' : 'flipY'
    m.setStyle({ ...style, [key]: !style[key] })
  }
  const mobileTools: Item[] = m.kernel?.formOnly
    ? [
        {
          label: '表单填充',
          on: m.filling,
          run: () => {
            m.filling = !m.filling
            m.notify()
          },
        },
      ]
    : m.image
      ? [
          { label: '调整颜色…', disabled: !m.canEdit, run: () => m.setModal('adjust') },
          { label: '移除背景…', disabled: !m.canEdit, run: () => m.setModal('background') },
          { label: '水平翻转', run: () => flip(true), disabled: !m.canEdit },
          { label: '垂直翻转', run: () => flip(false), disabled: !m.canEdit },
        ]
      : [{ label: '高亮标记', on: m.highlightOn, disabled: !m.canEdit, run: () => m.highlightText() }]
  const more: Item[] = [
    { label: '打开文件…', run: () => m.choose(), icon: 'folder' },
    ...mobileTools,
    null,
    ...modesMenu(m),
    null,
    { label: '显示检查器', run: () => m.setModal('inspector') },
    { label: '向左旋转', run: () => m.action('left'), disabled: !m.canEdit },
    { label: '撤销', disabled: !m.state.canUndo, run: () => m.action('undo') },
    { label: '重做', disabled: !m.state.canRedo, run: () => m.action('redo') },
    null,
    ...zoomOptions(m).slice(0, 4),
  ]
  const noSide = !m.visibleSidebar || m.narrow
  return (
    <div className={'topbar' + (m.searchOpen ? ' searching' : '')}>
      <div className="titlebar">
        {noSide && (
          <>
            {!m.narrow && <WindowButtons m={m} />}
            <ViewButton m={m} />
          </>
        )}
        <button
          className="title"
          title="文件菜单 · 打开或导出"
          aria-label={'文件菜单 ' + m.title}
          onClick={(e) => pop(e, fileMenu(m))}
        >
          <span>
            <strong>{m.title}</strong>
            {m.state.dirty && <small>已编辑</small>}
            <Icon name="down" size={12} />
          </span>
          <span className="subtitle">
            {m.image && m.pages.length === 1
              ? m.current?.format + ' 图像'
              : '页码：' + (m.index + 1) + '/' + m.pages.length}
            {m.state.readOnly ? ' · 只读' : m.kernel?.formOnly ? ' · 表单' : ''}
          </span>
        </button>
        <div className="actions">
          <div
            className="glass zoom-group"
            onContextMenu={(e) => {
              e.preventDefault()
              pop(e, zoomOptions(m))
            }}
          >
            <Button label="缩小" icon="minus" action={() => m.zoomBy(0.8)} />
            <Button
              label="实际大小"
              icon="actual"
              action={(e) => {
                if (e.altKey) pop(e, zoomOptions(m))
                else m.setZoom(1)
              }}
            />
            <Button label="放大" icon="plus" action={() => m.zoomBy(1.25)} />
          </div>
          {!m.image && (
            <div className="glass highlight-group">
              <Button
                label="高亮标记"
                icon="highlight"
                size={20}
                active={m.highlightOn}
                disabled={!m.canEdit}
                action={() => m.highlightText()}
              />
              <Button
                label="高亮标记选项"
                icon="down"
                size={13}
                disabled={!m.canEdit}
                action={(e) => pop(e, highlightMenu(m))}
              />
            </div>
          )}
          <div className="glass edit-group">
            <Button
              label="移除背景"
              icon="background"
              size={21}
              disabled={!m.image || !m.canEdit}
              action={() => m.setModal('background')}
            />
            <Button
              label="向左旋转"
              icon="rotate"
              size={20}
              disabled={!m.canEdit}
              action={(e) => m.action(e.altKey ? 'right' : 'left')}
            />
            {m.image ? (
              <Button
                label="翻转"
                icon="flip"
                disabled={!m.canEdit}
                action={(e) =>
                  pop(e, [
                    { label: '水平翻转', run: () => flip(true) },
                    { label: '垂直翻转', run: () => flip(false) },
                  ])
                }
              />
            ) : (
              <Button
                label="表单填充"
                icon="form"
                size={24}
                active={m.filling}
                disabled={!m.kernel?.formOnly}
                action={() => {
                  m.filling = !m.filling
                  m.notify()
                }}
              />
            )}
          </div>
          <Button
            label="标记"
            cls="glass lone"
            icon="markup"
            size={21}
            disabled={!m.canEdit}
            active={m.markup}
            action={() => m.setMarkup(!m.markup)}
          />
          <div className="glass share-group">
            <Button cls="info" label="检查器" icon="info" action={() => m.setModal('inspector')} />
            <Button label="共享与导出" icon="share" size={20} action={(e) => pop(e, shareMenu(m), 'right')} />
          </div>
          <Search m={m} />
          <Button label="搜索文档" cls="glass lone compact-search" icon="search" action={() => m.find()} />
          <Button label="更多" cls="glass lone more" icon="more" action={(e) => pop(e, more, 'right')} />
        </div>
      </div>
      {m.markup && <MarkupBar m={m} />}
    </div>
  )
}
