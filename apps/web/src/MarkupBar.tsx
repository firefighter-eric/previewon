import { Button, pop, type Item } from './Menu'
import { Icon } from './icons'
import { names, type Workspace, type Tool } from './workspace'
import { hex, type Kind } from './geometry'

const palette = [
  0x161616, 0xffffff, 0x9a9a9a, 0xe5353b, 0xff9124, 0xfed72a, 0x51b756, 0x0e84ef, 0x9c58e4, 0xf260a4,
]
const colorNames = ['黑色', '白色', '灰色', '红色', '橙色', '黄色', '绿色', '蓝色', '紫色', '粉色']
export function MarkupBar({ m }: { m: Workspace }) {
  const tool = (name: string, icon: string, mode: Tool) => (
    <Button
      label={name}
      icon={icon}
      size={17}
      active={mode === m.tool}
      action={() => m.use(mode === m.tool ? 'select' : mode)}
    />
  )
  function set<K extends 'fill' | 'weight' | 'size' | 'traits' | 'stroke'>(key: K, value: number) {
    m[key] = value
    if (m.mark) m.replace({ ...m.mark, [key === 'stroke' ? 'color' : key]: value })
    else m.notify()
  }
  function colors(fill = false): Item[] {
    const options: Item[] = palette.map((rgb, i) => ({
      label: colorNames[i],
      color: hex(rgb),
      run: () => set(fill ? 'fill' : 'stroke', fill ? rgb + 0x1000000 : rgb),
    }))
    if (fill) options.unshift({ label: '无填充', on: !m.fill, run: () => set('fill', 0) }, null)
    return options
  }
  const shapes: Kind[] = ['rectangle', 'ellipse', 'line', 'arrow', 'star', 'polygon']
  const arrow = <Icon name="down" size={12} />
  return (
    <div className="markup-wrap">
      <div className="markup-row">
        {tool('文本选择', 'select', 'select')}
        {tool('矩形选择', 'area', 'area')}
        {!m.image && <Button label="编校工具" icon="redact" size={17} action={() => m.setModal('redact')} />}
        {tool('速写', 'sketch', 'sketch')}
        {tool('绘制', 'ink', 'ink')}
        <i />
        <Button
          label="形状"
          icon="shapes"
          active={shapes.includes(m.tool as Kind)}
          action={(e) =>
            pop(
              e,
              shapes.map((kind) => ({
                icon: kind,
                label: names[kind],
                on: m.tool === kind,
                run: () => m.use(kind),
              })),
            )
          }
        >
          {arrow}
        </Button>
        {tool('文本', 'text', 'text')}
        <Button label="签名" icon="signature" size={24} action={() => m.setModal('signature')}>
          {arrow}
        </Button>
        {tool('备注', 'note', 'note')}
        <i />
        <Button
          label="形状样式"
          icon="weight"
          size={16}
          action={(e) =>
            pop(
              e,
              [1, 2, 3, 4, 6, 8, 12].map((n) => ({
                label: n + ' 磅',
                on: m.weight === n,
                run: () => set('weight', n),
              })),
            )
          }
        >
          {arrow}
        </Button>
        <Button label="边框颜色" action={(e) => pop(e, colors(), 'right')}>
          <span className="border-swatch" style={{ borderColor: hex(m.stroke) }} />
          {arrow}
        </Button>
        <Button label="填充颜色" action={(e) => pop(e, colors(true), 'right')}>
          <span
            className={'fill-swatch' + (!m.fill ? ' no-fill' : '')}
            style={{ backgroundColor: m.fill ? hex(m.fill) : '' }}
          />
          {arrow}
        </Button>
        <Button
          label="文字样式"
          action={(e) =>
            pop(
              e,
              [
                { label: '粗体', on: !!(m.traits & 1), run: () => set('traits', m.traits ^ 1) },
                { label: '斜体', on: !!(m.traits & 2), run: () => set('traits', m.traits ^ 2) },
                null,
                ...['左对齐', '居中', '右对齐'].map((label, i) => ({
                  label,
                  on: m.traits >> 2 === i,
                  run: () => set('traits', (m.traits & 3) + i * 4),
                })),
                null,
                ...[10, 12, 14, 16, 18, 20, 24, 32, 40, 48, 64].map((n) => ({
                  label: n + ' 磅',
                  on: m.size === n,
                  run: () => set('size', n),
                })),
              ],
              'right',
            )
          }
        >
          格式{arrow}
        </Button>
        {m.image && <Button label="调整颜色" icon="adjust" action={() => m.setModal('adjust')} />}
        <Button label="裁剪到所选" icon="crop" size={17} disabled={!m.area} action={() => m.applyCrop()} />
        {m.mark && <Button label="删除标记" icon="trash" size={16} action={() => m.deleteMark()} />}
      </div>
    </div>
  )
}
