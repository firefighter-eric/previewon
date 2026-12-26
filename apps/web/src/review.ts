import type { Workspace } from './workspace'
import type { Asset } from './documents'

// Only read files sharing a byte length. Hash fixed-size blocks so the check
// cannot require another complete copy of a large PDF in the browser heap.
const identities = new WeakMap<File, string>()
async function fingerprint(file: File, signal: AbortSignal) {
  const prior = identities.get(file)
  if (prior) return prior
  const block = 4 * 1024 * 1024,
    parts = [String(file.size)]
  for (let p = 0; p < file.size; p += block) {
    signal.throwIfAborted()
    const digest = await crypto.subtle.digest('SHA-256', await file.slice(p, p + block).arrayBuffer())
    parts.push(String.fromCharCode(...new Uint8Array(digest)))
  }
  signal.throwIfAborted()
  const value = parts.join('/')
  identities.set(file, value)
  return value
}

export async function review(m: Workspace, signal: AbortSignal) {
  const session = m.kernel!,
    pages = m.pages
  const bySize = new Map<number, Asset[]>()
  for (const a of new Set(pages.map((p) => m.asset(p)))) {
    if (!a.file.size) continue // Independently inserted blanks have no source bytes.
    if (!bySize.has(a.file.size)) bySize.set(a.file.size, [])
    bySize.get(a.file.size)!.push(a)
  }
  const identities = new Map<number, number>()
  for (const group of bySize.values()) {
    if (group.length < 2) continue
    const known = new Map<string, number>()
    for (const a of group) {
      const key = await fingerprint(a.file, signal)
      const first = known.get(key)
      if (first !== undefined) identities.set(a.id, first)
      else known.set(key, a.id)
    }
  }
  signal.throwIfAborted()
  if (m.kernel !== session || m.pages !== pages) throw Error('文档已更新')
  return session.review(pages, identities)
}
