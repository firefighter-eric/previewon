import { execFileSync } from 'node:child_process'
import { cpSync, existsSync, mkdirSync, mkdtempSync, renameSync, rmSync, writeFileSync } from 'node:fs'
import { join, relative, resolve, sep } from 'node:path'
import { root, out, web } from './modules.mjs'

// A clean archive made from the current esbuild manifest and known runtime
// files only. In particular no earlier chunks, local paths or QA fixtures.
export function archive(outputs, pdf) {
  const build = join(root, '.build')
  mkdirSync(build, { recursive: true })
  const temp = mkdtempSync(join(build, 'preview-web-'))
  try {
    const dir = join(temp, 'PreviewOn-Web')
    const site = join(dir, 'www')
    mkdirSync(join(site, 'assets'), { recursive: true })
    for (const output of Object.keys(outputs)) {
      const source = resolve(web, output)
      if (!source.startsWith(out + sep)) throw Error('Unexpected output directory')
      const name = relative(out, source)
      cpSync(source, join(site, name))
    }
    for (const name of [
      'index.html',
      'icon.png',
      'Field-Notes.pdf',
      'THIRD-PARTY-NOTICES.txt',
      'pdf.worker.min.mjs',
      'kernel.wasm',
    ]) {
      cpSync(join(out, name), join(site, name))
    }
    for (const name of ['cmaps', 'standard_fonts', 'iccs', 'wasm']) {
      if (existsSync(join(pdf, name))) cpSync(join(pdf, name), join(site, name), { recursive: true })
    }
    cpSync(join(web, 'tools/static.mjs'), join(dir, 'static.mjs'))
    writeFileSync(
      join(dir, 'start.mjs'),
      "import {fileURLToPath} from 'node:url'\nimport {serve} from './static.mjs'\nserve(fileURLToPath(new URL('./www/',import.meta.url)))\n",
    )
    writeFileSync(
      join(dir, 'README.txt'),
      [
        'PreviewOn · 本地预览版',
        '',
        '在有 Node.js 的电脑上解压此目录。进入包含 start.mjs 的文件夹，运行 node start.mjs。',
        '在本机浏览器中打开 http://127.0.0.1:4177/ ，可用 PORT 更改端口。按 Ctrl+C 停止服务。',
        '无需 npm、Rust 工具链或联网。静态服务仅监听本机。文件在本机浏览器处理。',
        '关闭标签页之前请下载并核对副本。裁剪和普通覆盖图形不能用于永久删除内容。',
        '这是开发预览，尚未通过全部平台与文件格式的兼容性验收。第三方声明见 www/THIRD-PARTY-NOTICES.txt。',
        '',
      ].join('\n'),
    )
    const zip = 'PreviewOn-Web.zip'
    execFileSync('zip', ['-q', '-X', '-r', zip, 'PreviewOn-Web'], { cwd: temp, stdio: 'inherit' })
    renameSync(join(temp, zip), join(root, 'dist', zip))
    console.log('dist/' + zip)
  } finally {
    rmSync(temp, { recursive: true, force: true })
  }
}
