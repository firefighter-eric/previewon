import { createRoot } from 'react-dom/client'
import { engine } from './engine'
import { Workspace, errorMessage } from './workspace'
import { App } from './main'
async function start() {
  const m = new Workspace(await engine())
  createRoot(document.getElementById('root')!).render(<App m={m} />)
  await m.sample()
}
void start().catch((error) => {
  const root = document.getElementById('root')!
  root.className = 'empty'
  root.textContent = 'PreviewOn 无法启动。' + errorMessage(error)
})
