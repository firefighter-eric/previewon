import { review as scanSources } from './review'
import { useEffect, useLayoutEffect, useRef, useState, type ReactNode, type PointerEvent } from 'react'
import { fileSize, neutral, clamp, type Style, type Point } from './geometry'
import { names, type Workspace } from './workspace'
import { createMark, distance, path, pointsBox } from './marks'
import './dialogs.css'
type Props = { m: Workspace }
const shortcutList = [
  ['打开文件', '⌘ O'],
  ['插入文件', '⇧ ⌘ O'],
  ['导出副本', '⌘ S'],
  ['导出选中页', '⇧ ⌘ S'],
  ['打印', '⌘ P'],
  ['显示或隐藏标记', '⇧ ⌘ A'],
  ['查找', '⌘ F'],
  ['查找选中文字', '⌘ E'],
  ['前往页面', '⌥ ⌘ G'],
  ['添加或移除书签', '⌘ D'],
  ['返回 / 前进', '⌘ [ / ]'],
  ['缩放', '⌘ − / +'],
  ['实际大小 / 自动缩放', '⌘ 1 / 0'],
  ['向左 / 右旋转', '⌘ L / R'],
  ['裁剪到所选', '⌘ K'],
  ['恢复完整页面', '⇧ ⌘ K'],
  ['撤销 / 重做', '⌘ Z / ⇧ ⌘ Z'],
  ['检查器', '⌘ I'],
]

function Panel({
  m,
  title,
  children,
  submit,
  action = '好',
  cancel = '取消',
  disabled = false,
  cls = '',
}: Props & {
  title: string
  children: ReactNode
  submit?: () => void
  action?: string
  cancel?: string
  disabled?: boolean
  cls?: string
}) {
  const ref = useRef<HTMLDialogElement>(null)
  useLayoutEffect(() => {
    const node = ref.current!
    node.showModal()
    const field = node.querySelector<HTMLInputElement | HTMLTextAreaElement>('[data-focus]')
    field?.focus()
    field?.select()
    return () => node.close()
  }, [])
  return (
    <dialog
      ref={ref}
      className={'panel ' + cls}
      aria-labelledby="panel-title"
      onCancel={(e) => {
        e.preventDefault()
        m.dismiss()
      }}
    >
      <form
        onSubmit={(e) => {
          e.preventDefault()
          if (!disabled) {
            if (submit) submit()
            else m.dismiss()
          }
        }}
      >
        <h2 id="panel-title">{title}</h2>
        <section>{children}</section>
        <footer>
          {submit && (
            <button className="secondary" type="button" onClick={() => m.dismiss()}>
              {cancel}
            </button>
          )}
          <button className="primary" disabled={disabled} type="submit">
            {action}
          </button>
        </footer>
      </form>
    </dialog>
  )
}
function TextEdit({ m }: Props) {
  const d = m.draft!
  const [value, set] = useState(d.item.text)
  const over = new TextEncoder().encode(value).length > 8192
  return (
    <Panel
      m={m}
      title={names[d.item.kind]}
      disabled={over || !value.trim()}
      submit={() => {
        const item = { ...d.item, text: value }
        m.dismiss()
        if (d.position === undefined) m.add(d.index, item)
        else m.splice(d.index, d.position, 1, [item], true)
      }}
    >
      <textarea
        data-focus
        aria-label="标记文字"
        rows={5}
        value={value}
        placeholder="输入文字"
        onChange={(e) => set(e.target.value)}
        onKeyDown={(e) => {
          if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) e.currentTarget.form?.requestSubmit()
        }}
      />
      {over && <p className="warning">文字超过 8 KB 上限</p>}
    </Panel>
  )
}
function Ask({ m }: Props) {
  const password = m.modal === 'password',
    goto = m.modal === 'goto',
    zoom = m.modal === 'zoom'
  const [value, set] = useState(
    password ? '' : goto ? String(m.index + 1) : zoom ? String(Math.round(m.actualScale * 100)) : m.title,
  )
  const label = password ? '输入密码' : goto ? '前往页面' : zoom ? '缩放比例 (%)' : '重新命名'
  const end = goto ? m.pages.length : 2000
  return (
    <Panel
      m={m}
      title={label}
      action={password ? '打开' : goto ? '前往' : '好'}
      disabled={!value || (!password && !value.trim())}
      submit={() => {
        if (password) {
          m.dismiss(value)
          return
        }
        if (goto) m.go(+value - 1)
        else if (zoom) m.setZoom(+value / 100)
        else m.title = value.trim()
        m.dismiss()
      }}
    >
      {password && <p>{m.prompt}</p>}
      <label>
        {goto ? '页码 (1–' + end + ')' : zoom ? '比例 (2–2000)' : password ? '密码' : '文件名'}
        <input
          data-focus
          type={password ? 'password' : goto || zoom ? 'number' : 'text'}
          value={value}
          min={zoom ? 2 : 1}
          max={end}
          autoComplete="off"
          onChange={(e) => set(e.target.value)}
          required
          maxLength={password ? 1024 : 256}
        />
      </label>
      {!goto && !zoom && !password && <p>此名称用于窗口和导出副本，原文件保持不变。</p>}
    </Panel>
  )
}
function Export({ m }: Props) {
  const [name, setName] = useState(m.outputName)
  const [type, setType] = useState(m.exportType)
  const [subset, setSubset] = useState(m.exportSelection)
  const f = m.frame(m.active)
  const [width, setWidth] = useState(String(Math.max(1, Math.round(f.width * (m.image ? 1 : 2)))))
  const [quality, setQuality] = useState(92)
  const height = Math.max(1, Math.round((+width * f.height) / f.width))
  const pdf = type === 'pdf'
  const count = subset ? m.indices.length : m.pages.length
  const crop = m.pages.some((p) => p.crop.width !== 1 || p.crop.height !== 1)
  return (
    <Panel
      m={m}
      title="导出"
      action="存储"
      disabled={!name.trim() || (!pdf && (height > 16384 || height * +width > 48000000))}
      submit={() => {
        m.dismiss()
        void m.write({ name, type, quality: quality / 100, width: +width, height, subset })
      }}
    >
      <label>
        存储为
        <input data-focus value={name} onChange={(e) => setName(e.target.value)} maxLength={180} />
      </label>
      <label>
        格式
        <select value={type} onChange={(e) => setType(e.target.value as typeof type)}>
          <option value="pdf">PDF</option>
          {!m.kernel?.formOnly && (
            <>
              <option value="png">PNG</option>
              <option value="jpeg">JPEG</option>
              <option value="webp">WebP</option>
            </>
          )}
        </select>
      </label>
      {pdf ? (
        <>
          <label>
            页面
            <select value={subset ? 'some' : 'all'} onChange={(e) => setSubset(e.target.value === 'some')}>
              <option value="all">全部页面（{m.pages.length}）</option>
              {!m.kernel?.formOnly && <option value="some">选中的页面（{m.indices.length}）</option>}
            </select>
          </label>
          <p>
            导出 {count} 页副本，保留原件。{crop ? '裁剪仅更改可见区域，不能删除敏感内容。' : ''}
          </p>
        </>
      ) : (
        <>
          <label>
            宽度（像素）
            <input
              type="number"
              min={1}
              max={16384}
              value={width}
              required
              onChange={(e) => setWidth(e.target.value)}
            />
          </label>
          <label>
            高度（像素）<output>{height}</output>
          </label>
          {type !== 'png' && (
            <label>
              质量 {quality}%
              <input
                type="range"
                min={10}
                max={100}
                value={quality}
                onChange={(e) => setQuality(+e.target.value)}
              />
            </label>
          )}
          <p>
            仅导出第 {m.index + 1} 页。{type === 'jpeg' ? '透明区域会转换为白色。' : ''}
          </p>
          {(height > 16384 || height * +width > 48000000) && <p className="warning">请减小图片尺寸。</p>}
        </>
      )}
    </Panel>
  )
}
function Info({ m }: Props) {
  const f = m.frame(m.active),
    a = m.current!
  const review = m.modal === 'review'
  const crops = m.pages.filter((p) => p.crop.width < 1 || p.crop.height < 1).length
  const [size, setSize] = useState<number | null>()
  const [pairs, setPairs] = useState<{ first: number; again: number }[] | null>()
  useEffect(() => {
    if (!review) return
    const ctrl = new AbortController()
    m.fullPDF(ctrl.signal)
      .then((blob) => {
        if (!ctrl.signal.aborted) setSize(blob.size)
      })
      .catch(() => {
        if (!ctrl.signal.aborted) setSize(null)
      })
    scanSources(m, ctrl.signal)
      .then((list) => {
        if (!ctrl.signal.aborted) setPairs(list)
      })
      .catch(() => {
        if (!ctrl.signal.aborted) setPairs(null)
      })
    return () => ctrl.abort()
  }, [m, review, m.pages])
  const rows = review
    ? [
        ['页面总计', m.pages.length],
        ['重复来源页', pairs === null ? '文件比对未完成' : (pairs?.length ?? '正在检查…')],
        ['裁剪过的页', crops],
        ['新增标记', m.pages.reduce((n, p) => n + p.layer.marks.length, 0)],
        ['书签', m.pages.filter((p) => p.layer.style.bookmarked).length],
        [
          '完整 PDF 大小',
          size === null
            ? '无法验证'
            : size === undefined
              ? '正在生成…'
              : fileSize(size) + '（' + size.toLocaleString() + ' 字节）',
        ],
        [
          '来源文件大小',
          fileSize([...new Set(m.pages.map((p) => m.asset(p)))].reduce((size, a) => size + a.file.size, 0)),
        ],
      ]
    : [
        ['名称', m.title],
        ['来源', a.name],
        ['类型', a.format],
        ['原件大小', fileSize(a.file.size)],
        ['来源页', m.active.offset + 1 + ' / ' + a.count],
        ['可见尺寸', Math.round(f.width) + ' × ' + Math.round(f.height) + (a.image ? ' 像素' : ' 磅')],
        ['旋转', f.turns * 90 + '°'],
        ['标题', a.title],
        ['作者', a.author],
        ['编辑权限', a.form ? '仅允许填写表单' : a.reason ? '只读 · ' + a.reason : '可以编辑副本'],
      ]
  return (
    <Panel
      m={m}
      title={review ? '导出前检查' : '检查器'}
      submit={review ? () => m.export() : undefined}
      action={review ? '继续导出…' : '完成'}
    >
      <dl>
        {rows.map(
          ([k, v]) =>
            v !== undefined &&
            v !== '' && (
              <div key={k}>
                <dt>{k}</dt>
                <dd>{v}</dd>
              </div>
            ),
        )}
      </dl>
      {review && !!pairs?.length && (
        <p>
          以下页面使用了相同的原始内容，编辑可能不同。点击页码可定位。
          <br />
          {pairs.slice(0, 12).map(({ first, again }) => (
            <button
              type="button"
              className="link"
              key={again}
              onClick={() => {
                m.dismiss()
                m.go(again)
              }}
            >
              第 {again + 1} 页与第 {first + 1} 页
            </button>
          ))}
          {pairs.length > 12 && '…'}
        </p>
      )}
      {review && size === null && <p className="warning">无法在检查时生成完整 PDF，请检查源文件。</p>}
      {review && size !== null && size !== undefined && size > 64 * 1024 * 1024 && (
        <p>超过缓存上限，保存时将重新编码，实际大小可能不同。</p>
      )}
      {review && <p>裁剪和覆盖形状不会清除原文。请检查备注和个人信息。</p>}
    </Panel>
  )
}
const sliders = [
  ['exposure', '曝光', 4],
  ['brightness', '亮度', 1],
  ['contrast', '对比度', 1],
  ['saturation', '饱和度', 1],
  ['warmth', '色温', 1],
  ['sharpness', '锐度', 2],
] as const
function Adjust({ m }: Props) {
  const initial = m.active.layer.style
  const [draft, set] = useState(initial)
  function change(style: Style) {
    set(style)
    m.settingsDraft = style
    m.notify()
  }
  return (
    <Panel
      m={m}
      title="调整颜色"
      cls="adjust-panel"
      submit={() => {
        m.dismiss()
        m.setStyle(draft)
      }}
    >
      {sliders.map(([key, label, max]) => (
        <label key={key}>
          {label}
          <input
            type="range"
            min={key === 'sharpness' ? 0 : -max}
            max={max}
            step=".01"
            value={draft[key]}
            onChange={(e) => change({ ...draft, [key]: +e.target.value })}
          />
          <output>{draft[key].toFixed(2)}</output>
        </label>
      ))}
      <button
        type="button"
        className="link"
        onClick={() =>
          change({
            ...neutral,
            flipX: initial.flipX,
            flipY: initial.flipY,
            bookmarked: initial.bookmarked,
            background: initial.background,
          })
        }
      >
        全部复位
      </button>
    </Panel>
  )
}
function Background({ m }: Props) {
  const initial = m.active.layer.style
  const [tolerance, set] = useState(initial.background || 24)
  useLayoutEffect(() => {
    m.settingsDraft = { ...initial, background: tolerance }
    m.notify()
  }, [m, initial, tolerance])
  return (
    <Panel
      m={m}
      title="移除背景"
      cls="adjust-panel"
      action="应用"
      submit={() => {
        m.dismiss()
        m.setStyle({ ...initial, background: tolerance })
      }}
    >
      <p>从边缘移除相连的相近色，适合纯色背景。导出为 PNG 可保留透明区域。</p>
      <label>
        容差
        <input type="range" min="0" max="150" value={tolerance} onChange={(e) => set(+e.target.value)} />
        <output>{tolerance}</output>
      </label>
      {initial.background !== 0 && (
        <button type="button" className="link" onClick={() => set(0)}>
          恢复背景
        </button>
      )}
    </Panel>
  )
}
function Signature({ m }: Props) {
  const [strokes, set] = useState<Point[][]>([])
  const active = useRef(false)
  const point = (e: PointerEvent<SVGSVGElement>) => {
    const r = e.currentTarget.getBoundingClientRect()
    return { x: clamp((e.clientX - r.left) / r.width) * 360, y: clamp((e.clientY - r.top) / r.height) * 150 }
  }
  const segments = strokes.filter((s) => s.length > 1)
  function place() {
    const f = m.frame(m.active)
    const scale = Math.min((f.width * 0.43) / 360, (f.height * 0.35) / 150)
    const points = segments
      .flat()
      .map(({ x, y }) => ({ x: f.width * 0.5 + scale * (x - 180), y: f.height * 0.5 + scale * (y - 75) }))
    const mark = createMark('signature', pointsBox(points, f), points, f, {
      stroke: 0x141419,
      fill: 0,
      weight: clamp(scale * 2, 0.1, 128),
      size: m.size,
      traits: 0,
    })
    mark.strokeLengths = segments.map((line) => line.length)
    m.dismiss()
    m.splice(m.index, m.marks.length, 0, [mark], true)
  }
  return (
    <Panel
      m={m}
      title="创建签名"
      cls="signature-panel"
      action="插入"
      disabled={!segments.length}
      submit={place}
    >
      <p>请在下方签名。手写笔迹仅用于此文档，不具备数字证书效力。</p>
      <svg
        className="sign-pad"
        viewBox="0 0 360 150"
        onPointerDown={(e) => {
          if (!e.isPrimary || e.button !== 0) return
          e.currentTarget.setPointerCapture(e.pointerId)
          active.current = true
          set([...strokes, [point(e)]])
        }}
        onPointerMove={(e) => {
          if (!active.current || !e.isPrimary) return
          const q = point(e),
            line = strokes.at(-1)
          if (!line || distance(line.at(-1)!, q) < 0.5) return
          set([...strokes.slice(0, -1), [...line, q]])
        }}
        onPointerUp={() => {
          active.current = false
        }}
        onPointerCancel={() => {
          active.current = false
        }}
      >
        <path d="M12 109H348" stroke="#36a2ff" strokeWidth=".8" />
        {segments.map((s, i) => (
          <path
            key={i}
            d={path(s)}
            fill="none"
            stroke="#141419"
            strokeLinecap="round"
            strokeLinejoin="round"
            strokeWidth={2}
          />
        ))}
      </svg>
      <button type="button" className="link" onClick={() => set([])}>
        清除
      </button>
    </Panel>
  )
}
export function Dialogs({ m }: Props) {
  switch (m.modal) {
    case 'text':
      return <TextEdit m={m} />
    case 'background':
      return <Background m={m} />
    case 'adjust':
      return <Adjust m={m} />
    case 'signature':
      return <Signature m={m} />
    case 'export':
      return <Export m={m} />
    case 'goto':
    case 'zoom':
    case 'password':
    case 'rename':
      return <Ask m={m} />
    case 'review':
    case 'inspector':
      return <Info m={m} />
    case 'shortcuts':
      return (
        <Panel m={m} title="键盘快捷键">
          <dl>
            {shortcutList.map(([k, v]) => (
              <div key={k}>
                <dt>{k}</dt>
                <dd>
                  <kbd>{v}</kbd>
                </dd>
              </div>
            ))}
          </dl>
          <p>Windows 和 Linux 使用 Ctrl 代替 ⌘。浏览器可能保留部分快捷键。</p>
        </Panel>
      )
    case 'redact':
      return (
        <Panel
          m={m}
          title="编校副本"
          action={m.area ? '导出图像型 PDF…' : '选取区域'}
          submit={() => {
            const area = m.area
            m.dismiss()
            if (!area) m.use('area')
            else
              void m.write({
                type: 'pdf',
                name: m.title.replace(/\.pdf$/i, '') + ' - 编校副本',
                redact: area,
              })
          }}
        >
          <p>
            {m.area
              ? '仅将当前选区涂黑。新 PDF 的所有页面会转为图像，文字搜索、链接、原始元数据和可编辑标记都不会保留。原件保持不变。导出后请逐页核对。'
              : '先在单页上拖出要遮盖的矩形，再点编校工具导出图像型副本。普通形状和裁剪不能删除原文。'}
          </p>
        </Panel>
      )
    case 'confirm':
      return (
        <Panel m={m} title="放弃更改？" submit={() => m.dismiss('yes')} action="放弃更改">
          <p>{m.prompt}</p>
        </Panel>
      )
    default:
      return (
        <Panel m={m} title="无法完成操作">
          <p>{m.error}</p>
        </Panel>
      )
  }
}
