import { createRoot } from 'react-dom/client'
import { flushSync } from 'react-dom'
import { App } from '../src/main'
import { Workspace } from '../src/workspace'
import type { Engine } from '../src/geometry'

// Exercise the real React event handlers with a synthetic, browser-owned
// FileList. Avoid a native file chooser and cancel all test downloads.
export async function fileEvents(api: Engine, waitFor: (m: Workspace, done: () => boolean) => Promise<void>) {
  const host = document.createElement('div')
  host.hidden = true
  document.body.append(host)
  const title = document.title
  const root = createRoot(host)
  const w = new Workspace(api)
  let requested = ''
  function intercept(e: MouseEvent) {
    if (e.target instanceof HTMLAnchorElement && e.target.download) {
      e.preventDefault()
      requested = e.target.download
    }
  }
  document.addEventListener('click', intercept, true)
  try {
    flushSync(() => root.render(<App m={w} />))
    const input = host.querySelector('input[type=file]') as HTMLInputElement
    const transfer = new DataTransfer()
    const data = await (await fetch('./Field-Notes.pdf')).blob()
    transfer.items.add(new File([data], 'sample.pdf', { type: 'application/pdf' }))
    input.files = transfer.files
    input.dispatchEvent(new Event('change', { bubbles: true }))
    await waitFor(w, () => !w.busy && !!w.active)
    if (w.title !== 'sample.pdf' || w.pages.length !== 4) throw Error('选择文件没有触发加载')
    flushSync(() => w.toggleSidebar('thumbs'))
    const side = host.querySelector('aside')
    if (!side) throw Error('未显示缩略图边栏')
    const image = new DataTransfer()
    image.items.add(new File([await (await fetch('./icon.png')).blob()], 'image.png', { type: 'image/png' }))
    side.dispatchEvent(new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer: image }))
    await waitFor(w, () => !w.busy)
    if (Number(w.pages.length) !== 5 || !w.image || w.index !== 1) throw Error('拖到边栏没有在后方插图')
    await w.write({ name: 'check', type: 'pdf', subset: true })
    if (!w.state.dirty || w.pendingSave !== undefined) throw Error('选页下载不应标记已保存')
    await w.write({ name: 'check', type: 'pdf' })
    if (requested !== 'check.pdf' || !w.state.dirty || w.pendingSave !== w.state.revision)
      throw Error('未确认写入就清除了修改提示')
    w.action('right')
    w.confirmDownload(true)
    if (!w.state.dirty) throw Error('迟到的确认清除了后续编辑')
    await w.write({ name: 'check', type: 'pdf' })
    w.confirmDownload(true)
    if (w.state.dirty) throw Error('确认整份下载后仍显示已修改')
    const main = host.querySelector('main')!
    main.dispatchEvent(new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer: transfer }))
    await waitFor(w, () => !w.busy)
    if (w.image || w.pages.length !== 4) throw Error('拖到正文未更换文档')
  } finally {
    document.removeEventListener('click', intercept, true)
    root.unmount()
    host.remove()
    document.title = title
    if (!w.state.dirty) await w.close()
  }
}
