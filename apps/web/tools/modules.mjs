import { existsSync, readFileSync } from 'node:fs'
import { dirname, join, resolve, delimiter } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'

export const web = resolve(dirname(fileURLToPath(import.meta.url)), '..')
export const root = resolve(web, '../..')
export const testing = process.argv.includes('--qa')
export const out = join(root, testing ? '.build/web-qa' : 'dist/PreviewOn-Web')
const local = join(root, '.cache/web-modules.json')
const extra = existsSync(local) ? JSON.parse(readFileSync(local, 'utf8')) : []
export const modules = [
  join(web, 'node_modules'),
  join(root, 'node_modules'),
  ...(process.env.NODE_PATH || '').split(delimiter).filter(Boolean),
  ...extra,
]
export function folder(name) {
  for (const dir of modules) {
    const path = join(dir, name)
    if (existsSync(join(path, 'package.json'))) return path
  }
  throw Error(
    'Missing ' +
      name +
      '. Point NODE_PATH at an existing node_modules directory. No packages have been installed.',
  )
}
export const dependency = (name) => createRequire(import.meta.url)(folder(name))
export const wasm = join(root, 'target/wasm32-unknown-unknown/release/previewon_ffi.wasm')
