import { fileEvents } from './interactions'
import { internalLinks } from '../src/PageLinks'
import { PDFDocument, PDFName, PDFDict } from 'pdf-lib'
import { engine } from '../src/engine'
import { Kernel, neutral, kinds, type Mark, type Point } from '../src/geometry'
import { createMark, inView, onPage, moveTo } from '../src/marks'
import { decode, release, textAt, renderTo, annotationsAt, type Asset } from '../src/documents'
import { Workspace } from '../src/workspace'
import { review } from '../src/review'
import { generate } from '../src/export'

let failures = 0,
  checks = 0
const status = document.querySelector('strong')!
function check(ok: unknown, description: string): asserts ok {
  if (!ok) throw Error(description)
}
async function test(name: string, run: () => unknown | Promise<unknown>) {
  const li = document.createElement('li')
  document.querySelector('ol')!.append(li)
  li.textContent = '… ' + name
  checks++
  const start = performance.now()
  try {
    const note = await run()
    li.className = 'passed'
    li.textContent = '✓ ' + name + '　' + Math.round(performance.now() - start) + ' ms ' + (note ?? '')
  } catch (error) {
    ++failures
    li.className = 'failed'
    li.textContent = '✕ ' + name + ' — ' + (error instanceof Error ? error.message : String(error))
  }
}
function waitFor(m: Workspace, condition: () => boolean) {
  if (condition()) return Promise.resolve()
  return new Promise<void>((resolve, reject) => {
    const timer = setTimeout(() => {
      stop()
      reject(Error('超时'))
    }, 8000)
    const stop = m.subscribe(() => {
      if (condition()) {
        clearTimeout(timer)
        stop()
        resolve()
      }
    })
  })
}
function canvas(w: number, h: number) {
  const c = document.createElement('canvas')
  c.width = w
  c.height = h
  return c
}
const pixel = (c: HTMLCanvasElement, x: number, y: number) =>
  Array.from(c.getContext('2d')!.getImageData(x, y, 1, 1).data)
const png = (c: HTMLCanvasElement) =>
  new Promise<File>((resolve, reject) =>
    c.toBlob((blob) =>
      blob ? resolve(new File([blob], 'test.png', { type: 'image/png' })) : reject(Error('PNG 编码失败')),
    ),
  )
const open = (b: Blob) => decode(new File([b], 'output.pdf'), 101, async () => null)
async function render(asset: Asset, i = 0) {
  const first = await asset.pdf!.getPage(i + 1)
  const viewport = first.getViewport({ scale: 1 })
  const c = canvas(Math.round(viewport.width), Math.round(viewport.height))
  await first.render({ viewport, canvas: c }).promise
  return c
}
const job = { name: 'test', type: 'pdf' } as const
const theme = { stroke: 0xef2525, fill: 0x1ef2525, weight: 1, size: 16, traits: 0 }
async function run() {
  const api = await engine()
  const m = new Workspace(api)
  await test('本地 PDF 打开与第一页光栅化', async () => {
    await m.sample()
    check(m.pages.length === 4 && !m.state.readOnly, m.error || m.current?.reason || '打开失败')
    const c = canvas(800, 560)
    await renderTo(c, m.current!, m.active, new AbortController().signal)
    check(pixel(c, 7, 5)[0] < 245, '封面无内容')
    document.querySelector('section')!.append(c)
  })
  await test('完整原件直出，逐字节一致', async () => {
    const data = await generate(m, job)
    const a = new Uint8Array(await m.current!.file.arrayBuffer())
    const b = new Uint8Array(await data.arrayBuffer())
    check(b.length === a.length && b.every((v, i) => a[i] === v), '原件发生变化')
  })
  await test('中文搜索、匹配位置和兼容汉字', async () => {
    m.search('湖岸')
    await waitFor(m, () => !m.searching)
    check(m.results.map((r) => r.index).join() === '1,2,3', '页号不符')
    m.seek(2)
    check(m.index === 3, '未定位到末页')
    m.search('手记')
    await waitFor(m, () => !m.searching)
    check(m.results.length >= 1, '汉字编码未规范化')
    m.closeSearch()
    m.go(0)
  })
  await test('批量移动、删除、空白、撤销、重做与目录定位', async () => {
    m.select(1)
    m.select(3, false, true)
    m.action('move', 0)
    check(m.pages.map((p) => p.offset).join() === '1,3,0,2', '移动顺序')
    m.action('remove')
    check(m.pages.map((p) => p.offset).join() === '0,2', '删除后顺序')
    m.action('undo')
    m.action('undo')
    m.action('redo')
    m.action('undo')
    check(m.pages.map((p) => p.offset).join() === '0,1,2,3', '历史恢复')
    m.insertBlank()
    check(m.pages.length === 5, '插入空白')
    m.action('undo')
    const chapters = await m.directory('outline', new AbortController().signal)
    check(chapters.length === 4, '内置目录未读到')
  })
  await test('选页导出、书签、目录映射与原件文字保留', async () => {
    m.go(1)
    m.bookmark()
    m.select(3, false, true)
    const b = await generate(m, { ...job, subset: true })
    const copy = await open(b)
    try {
      check(copy.count === 2, '副本页数')
      check((await textAt(copy, 0)).text.includes('雾过松林'), '副本文字丢失')
      const tree = await copy.pdf!.getOutline()
      check(tree.length === 3, '目录项数量不正确')
      for (const entry of tree) {
        const dest = entry.dest as any[]
        const n = await copy.pdf!.getPageIndex(dest[0])
        check(n >= 0 && n < 2, '目录目标缺失')
      }
    } finally {
      release(copy)
    }
    m.action('undo')
  })
  for (let turn = 0; turn < 4; turn++) {
    await test('旋转 ' + turn * 90 + '°、局部裁剪和新增图形位置', async () => {
      const w = new Workspace(api)
      await w.sample()
      w.go(1)
      const region = onPage({ x: 23, y: 123, width: 354, height: 317 }, w.frame(w.active))
      for (let n = 0; n < turn; n++) w.action('right')
      w.area = inView(region, w.frame(w.active))
      w.applyCrop()
      const f = w.frame(w.active)
      const width = turn % 2 ? 317 : 354,
        height = turn % 2 ? 354 : 317
      check(Math.abs(f.width - width) < 0.01 && Math.abs(f.height - height) < 0.01, '裁剪尺寸不符')
      const r = { x: 29, y: 66, width: 89, height: 54 }
      w.add(w.index, createMark('rectangle', r, [], f, theme))
      const output = await generate(w, { ...job, subset: true })
      const copy = await open(output)
      try {
        const c = await render(copy)
        check(c.width === width && c.height === height, '回读方向错误')
        const p = pixel(c, 45, 88)
        check(p[0] > 190 && p[1] < 75 && p[2] < 75, '图形位置偏移 ' + p.join())
        check((await textAt(copy, 0)).text.includes('雾过松林'), '目标文字丢失')
        if (turn === 1) document.querySelector('section')!.append(c)
      } finally {
        release(copy)
      }
      w.action('undo')
      w.action('undo')
      for (let n = 0; n < turn; n++) w.action('undo')
      await w.close()
    })
  }
  await test('13 种新增 PDF 批注可识别，复制页之间保持独立', async () => {
    const w = new Workspace(api)
    await w.sample()
    w.go(0)
    w.action('duplicate')
    w.go(0)
    const f = w.frame(w.active)
    const marks: Mark[] = kinds.map((kind, i) => {
      const rect = { x: (i % 4) * 190 + 10, y: Math.floor(i / 4) * 114 + 56, width: 130, height: 69 }
      const { x, y } = rect
      let points: Point[] = []
      if (kind === 'line' || kind === 'arrow')
        points = [
          { x, y },
          { x: x + 130, y: y + 65 },
        ]
      if (kind === 'ink' || kind === 'signature')
        points = [
          { x, y },
          { x: x + 30, y: y + 50 },
          { x: x + 127, y: y + 39 },
        ]
      const m = createMark(kind, rect, points, f, theme)
      if (kind === 'text' || kind === 'note') {
        m.text = '图文注解 ' + kind
        m.color = 0x202026
        m.fill = 0x1ffeda4
      }
      return m
    })
    w.splice(0, 0, 0, marks)
    const copy = await open(await generate(w, job))
    try {
      const ann = await annotationsAt(copy, 0)
      const other = await annotationsAt(copy, 1)
      check(ann.length === 13 && other.length === 0, '批注数量 ' + ann.length + ' / ' + other.length)
      check(
        ann.map((a) => a.subtype).join() ===
          'Highlight,Underline,StrikeOut,Square,Circle,Line,Line,Ink,FreeText,Text,Ink,Polygon,Polygon',
        '类型 ' + ann.map((a) => a.subtype).join(),
      )
      check(
        ann[8].contentsObj.str === '图文注解 text' && ann[9].contentsObj.str === '图文注解 note',
        '批注文字不符',
      )
      const c = await render(copy)
      check(pixel(c, 75, 205)[0] > 200, '椭圆未显示')
      document.querySelector('section')!.append(c)
    } finally {
      release(copy)
    }
    w.action('undo')
    w.action('undo')
    await w.close()
  })
  await test('裁到插画区会隐藏文字，恢复 CropBox 后可读原文', async () => {
    const w = new Workspace(api)
    await w.sample()
    w.go(1)
    w.action('right')
    w.action('right')
    w.area = { x: 66, y: 96, width: 354, height: 317 }
    w.applyCrop()
    const output = await generate(w, { ...job, subset: true })
    const cropped = await open(output)
    const raw = await PDFDocument.load(await output.arrayBuffer())
    raw.getPage(0).setCropBox(0, 0, 800, 560)
    const restored = await open(new Blob([new Uint8Array(await raw.save())], { type: 'application/pdf' }))
    try {
      check(!(await textAt(cropped, 0)).text.includes('雾过松林'), '选区意外包含标题')
      check((await textAt(restored, 0)).text.includes('雾过松林'), '恢复可见区域后仍没有原文')
    } finally {
      release(cropped)
      release(restored)
    }
    w.action('undo')
    w.action('undo')
    w.action('undo')
    await w.close()
  })
  await test('编校副本无文本层、无原目录、无注解且选区为黑色', async () => {
    m.go(1)
    const data = await generate(m, { ...job, redact: { x: 39, y: 517, width: 132, height: 37 } })
    const copy = await open(data)
    try {
      const c = await render(copy, 1)
      check(copy.count === 4 && !(await copy.pdf!.getOutline())?.length, '编校目录或页数')
      for (let i = 0; i < 4; i++) {
        check(!(await textAt(copy, i)).text.length, '有原文残留')
        check(!(await annotationsAt(copy, i)).length, '有标记残留')
      }
      check(
        pixel(c, 45, 526)
          .slice(0, 3)
          .every((n) => n === 0),
        '选区未覆盖',
      )
      document.querySelector('section')!.append(c)
    } finally {
      release(copy)
    }
  })
  await test('图片边缘透明、色彩、翻转、撤销与导出 PNG', async () => {
    const c = canvas(160, 100)
    const ctx = c.getContext('2d')!
    ctx.fillStyle = 'white'
    ctx.fillRect(0, 0, 160, 100)
    ctx.fillStyle = '#135ba4'
    ctx.fillRect(20, 20, 57, 60)
    const w = new Workspace(api)
    await w.load([await png(c)])
    w.setStyle({ ...neutral, flipX: true, warmth: 0.4, background: 20 })
    const output = await generate(w, { type: 'png', name: 'test', width: 160, height: 100 })
    const img = await createImageBitmap(output)
    ctx.clearRect(0, 0, 160, 100)
    ctx.drawImage(img, 0, 0)
    img.close()
    check(pixel(c, 32, 43)[3] === 0, '翻转或透明度不正确')
    const mid = pixel(c, 120, 43)
    check(mid[3] === 255 && mid[0] > 31 && mid[2] < 160, '调色未生效 ' + mid.join())
    w.action('undo')
    check(w.active.layer.style.background === 0, '无法恢复')
    await w.close()
  })
  await test('可填写的文本、复选框和下拉框，导出后保留字段值和编辑权', async () => {
    const pdf = await PDFDocument.create(),
      page = pdf.addPage([480, 400])
    const form = pdf.getForm()
    const text = form.createTextField('Name')
    text.setText('Before')
    text.addToPage(page, { x: 40, y: 315, width: 198, height: 26 })
    const box = form.createCheckBox('Confirmed')
    box.addToPage(page, { x: 40, y: 255, width: 18, height: 18 })
    const list = form.createDropdown('Season')
    list.setOptions(['Spring', 'Summer'])
    list.select('Spring')
    list.addToPage(page, { x: 40, y: 197, width: 168, height: 23 })
    const original = await pdf.save()
    const w = new Workspace(api)
    await w.load([new File([new Uint8Array(original)], 'values.pdf')])
    const widgets = w.current?.form?.byPage.get(0)
    check(
      widgets?.length === 3 && w.kernel?.formOnly && !w.canEdit && w.canSave,
      '无法识别表单 ' + (w.current?.reason || w.error),
    )
    const name = widgets.find((x) => x.type === 'text')!,
      confirmed = widgets.find((x) => x.type === 'checkbox')!,
      season = widgets.find((x) => x.type === 'combobox')!
    w.field(name, '北境 PreviewOn')
    w.field(confirmed, confirmed.on)
    w.field(season, 'Summer')
    w.action('undo')
    check(!w.active.layer.fields?.has(season.key), '未撤销选择')
    w.action('redo')
    const out = await generate(w, job)
    const reopened = await PDFDocument.load(await out.arrayBuffer())
    const saved = reopened.getForm()
    check(saved.getTextField('Name').getText() === '北境 PreviewOn', '回读文字不符')
    check(saved.getCheckBox('Confirmed').isChecked(), '复选框未勾选')
    check(saved.getDropdown('Season').getSelected()[0] === 'Summer', '下拉选择未保存')
    const copy = await open(out)
    try {
      check(copy.form, '重新打开后无法继续填写')
    } finally {
      release(copy)
    }
    w.action('undo')
    w.action('undo')
    w.action('undo')
    await w.close()
  })
  await test('复杂表单只读和错误文件保护', async () => {
    const pdf = await PDFDocument.create(),
      a = pdf.addPage()
    const pw = pdf.getForm().createTextField('name')
    pw.enablePassword()
    pw.addToPage(a)
    const bytes = await pdf.save()
    const w = new Workspace(api)
    await w.load([new File([new Uint8Array(bytes)], 'form.pdf')])
    check(!w.canEdit && !w.canSave && w.current?.reason, '表单不应被不可逆重写')
    const prev = w.current
    await w.load([new File(['bad'], 'bad.pdf')])
    check(w.current === prev && w.modal === 'error', '错误文件替换了原件')
    w.dismiss()
    await w.close()
  })
  await test('不连续多选移动、重做和按文档顺序导出', async () => {
    const w = new Workspace(api)
    await w.sample()
    w.select(0)
    w.select(3, false, true)
    w.move(0, 2)
    check(
      w.pages.map((p) => p.offset).join() === '1,2,0,3' && w.indices.join() === '2,3',
      '非连续选择移动到错误位置',
    )
    w.action('undo')
    check(w.indices.join() === '0,3', '未恢复原来的选区')
    w.action('redo')
    w.shiftPages(-1)
    check(w.pages.map((p) => p.offset).join() === '1,0,3,2', '选中页面上移失败')
    const out = await open(await generate(w, { ...job, subset: true }))
    try {
      check(out.count === 2 && (await textAt(out, 1)).text.includes('04 / 04'), '提取页顺序错误')
    } finally {
      release(out)
      w.action('undo')
      w.action('undo')
      await w.close()
    }
  })
  await test('内部跳转跟随重排，提取后去掉指向未选页的引用', async () => {
    const doc = await PDFDocument.create()
    const first = doc.addPage([320, 240])
    doc.addPage([330, 240])
    const last = doc.addPage([340, 240])
    const ctx = doc.context
    first.node.addAnnot(
      ctx.register(
        ctx.obj({
          Type: 'Annot',
          Subtype: 'Link',
          P: first.ref,
          Rect: [10, 20, 90, 50],
          Dest: [last.ref, 'Fit'],
        }),
      ),
    )
    first.node.addAnnot(
      ctx.register(
        ctx.obj({
          Type: 'Annot',
          Subtype: 'Link',
          Rect: [10, 60, 90, 90],
          A: { S: 'GoTo', D: [last.ref, 'Fit'] },
        }),
      ),
    )
    const w = new Workspace(api)
    await w.load([new File([new Uint8Array(await doc.save())], 'links.pdf')])
    const links = await internalLinks(w.current!, 0)
    check(links.length === 2 && links.every((l) => l.offset === 2), '原始跳转错误')
    w.move(2, 0)
    const out = await open(await generate(w, job))
    try {
      const targets = await internalLinks(out, 1)
      check(targets.length === 2 && targets.every((l) => l.offset === 0), '链接没有指向重排后的页')
    } finally {
      release(out)
    }
    w.go(1)
    const only = await generate(w, { ...job, subset: true })
    const verify = await PDFDocument.load(await only.arrayBuffer())
    const pages = verify.context
      .enumerateIndirectObjects()
      .filter(([, v]) => v instanceof PDFDict && v.lookup(PDFName.of('Type')) === PDFName.of('Page'))
    check(pages.length === 1 && !verify.getPage(0).node.Annots()?.size(), '未选页面仍被链接引用')
    w.action('undo')
    await w.close()
  })
  await test('导出前检查复用副本，后续编辑和换文档使缓存失效', async () => {
    const w = new Workspace(api)
    await w.sample()
    w.action('left')
    const reviewed = await w.fullPDF()
    check((await w.fullPDF()) === reviewed, '同一版本的 PDF 未复用')
    const stop = new AbortController()
    stop.abort()
    let cancelled = false
    try {
      await w.fullPDF(stop.signal)
    } catch {
      cancelled = true
    }
    check(cancelled, '取消后仍读取了副本')
    w.action('undo')
    check((await w.fullPDF()) === w.current!.file, '撤销后误用了缓存')
    await w.sample()
    check((await w.fullPDF()) === w.current!.file, '换文档后误用了缓存')
    await w.close()
  })
  await test('Rust 比对来源字节、重复页与不同名称', async () => {
    const w = new Workspace(api)
    const original = await (await fetch('./Field-Notes.pdf')).blob()
    await w.load([new File([original], 'first.pdf'), new File([original], 'renamed.pdf')])
    const pairs = await review(w, new AbortController().signal)
    check(pairs.length === 4 && pairs[3].first === 3 && pairs[3].again === 7, '未识别相同来源')
    w.insertBlank()
    check((await review(w, new AbortController().signal)).length === 4, '空白页被误判')
    w.action('undo')
    await w.close()
  })
  await test('混合尺寸长文档直接跳转并提取末页', async () => {
    const pdf = await PDFDocument.create()
    for (let i = 0; i < 96; i++) pdf.addPage(i === 95 ? [216, 510] : [420, 300])
    const w = new Workspace(api)
    await w.load([new File([new Uint8Array(await pdf.save())], 'different.pdf')])
    w.go(95)
    const output = await open(await generate(w, { ...job, subset: true }))
    try {
      check(
        output.count === 1 && output.sizes[0].width === 216 && output.sizes[0].height === 510,
        '末页沿用了首页尺寸',
      )
    } finally {
      release(output)
      await w.close()
    }
  })
  await test('手写签名整体移动和缩放，独立笔画写成一条墨迹注解', async () => {
    const w = new Workspace(api)
    const pdf = await PDFDocument.create()
    pdf.addPage([320, 240])
    await w.load([new File([new Uint8Array(await pdf.save())], 'signature.pdf')])
    const f = w.frame(w.active)
    const signature = createMark(
      'signature',
      { x: 20, y: 30, width: 90, height: 50 },
      [
        { x: 20, y: 30 },
        { x: 110, y: 30 },
        { x: 20, y: 80 },
        { x: 110, y: 80 },
      ],
      f,
      { ...theme, weight: 5 },
    )
    signature.strokeLengths = [2, 2]
    w.add(0, signature)
    check(w.mark?.strokeLengths?.join() === '2,2', '编辑时签名没有保留笔画')
    w.replace(moveTo(w.mark, { x: 60, y: 55, width: 200, height: 110 }, f))
    const blob = await generate(w, job)
    const copy = await open(blob)
    try {
      const ink = await annotationsAt(copy, 0)
      check(
        ink.length === 1 && ink[0].subtype === 'Ink' && ink[0].inkLists.length === 2,
        '导出后没有保留独立笔画',
      )
      const c = await render(copy)
      check(pixel(c, 160, 55)[1] < 110 && pixel(c, 160, 165)[1] < 110, '签名移动或缩放后错位')
      check(pixel(c, 160, 110)[1] > 245, '两笔间出现多余连线')
    } finally {
      release(copy)
    }
    w.deleteMark()
    check(!w.marks.length, '未整组删除签名')
    w.action('undo')
    w.action('undo')
    w.action('undo')
    check(!w.marks.length && !w.state.dirty, '未恢复原始文档')
    await w.close()
  })
  await test('文件输入、拖入正文和侧栏、下载确认与版本保护', () => fileEvents(api, waitFor))
  await test('1,200 页 Rust 编辑和读取快照', () => {
    const k = new Kernel(api, [{ id: 1, count: 1200 }])
    const times: number[] = []
    try {
      k.snapshot()
      for (let i = 0; i < 50; i++) {
        const start = performance.now()
        k.batch('right', [1, 11, 341, 791, 1062])
        k.snapshot()
        times.push(performance.now() - start)
      }
      times.sort((a, b) => a - b)
      return '中位数 ' + times[25].toFixed(2) + ' ms，P95 ' + times[47].toFixed(2) + ' ms'
    } finally {
      k.dispose()
    }
  })
  status.textContent = checks - failures + ' / ' + checks + ' 通过'
  status.className = failures ? 'failed' : 'passed'
}
void run().catch((error) => {
  status.textContent = String(error)
  status.className = 'failed'
})
