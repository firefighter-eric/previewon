import { createRoot } from 'react-dom/client'
import { PDFDocument, rgb, StandardFonts } from 'pdf-lib'
import { engine } from '../src/engine'
import { App } from '../src/main'
import { Workspace } from '../src/workspace'

async function sample(name: string) {
  if (name === '表单') {
    const pdf = await PDFDocument.create(),
      page = pdf.addPage([480, 400])
    const font = await pdf.embedFont(StandardFonts.HelveticaBold)
    page.drawText('FIELD NOTES', { x: 38, y: 350, size: 16, font, color: rgb(0.18, 0.23, 0.32) })
    page.drawText('Name', { x: 40, y: 287, size: 13 })
    page.drawText('Confirmed', { x: 75, y: 230, size: 13 })
    page.drawText('Season', { x: 40, y: 179, size: 13 })
    const form = pdf.getForm()
    const text = form.createTextField('Name')
    text.addToPage(page, { x: 132, y: 278, width: 245, height: 29 })
    const box = form.createCheckBox('Confirmed')
    box.addToPage(page, { x: 40, y: 225, width: 18, height: 18 })
    const list = form.createDropdown('Season')
    list.setOptions(['Spring', 'Summer'])
    list.select('Spring')
    list.addToPage(page, { x: 132, y: 170, width: 215, height: 29 })
    return new File([new Uint8Array(await pdf.save())], '观察记录.pdf', { type: 'application/pdf' })
  }
  if (name === '长文档') {
    const pdf = await PDFDocument.create()
    for (let i = 1; i <= 1200; i++) {
      const p = pdf.addPage(i % 8 === 0 ? [540, 700] : [490, 560])
      p.drawText('PAGE ' + i + ' / 1200', { x: 48, y: 450, size: 25 })
    }
    return new File([new Uint8Array(await pdf.save({ objectsPerTick: 5000 }))], '1200.pdf', {
      type: 'application/pdf',
    })
  }
  const blob = await (await fetch('./icon.png')).blob()
  return new File([blob], 'PreviewOn.png', { type: 'image/png' })
}
async function run() {
  const m = new Workspace(await engine())
  createRoot(document.getElementById('root')!).render(<App m={m} />)
  await m.load([await sample(decodeURIComponent(location.hash.slice(1)))])
}
void run()
