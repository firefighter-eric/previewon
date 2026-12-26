import { instantiate, type Engine } from './geometry'
let ready: Promise<Engine> | undefined
export function engine() {
  return (ready ??= (async () => {
    const response = await fetch(new URL('kernel.wasm', self.location.href))
    if (!response.ok) throw Error('无法载入文档内核')
    return instantiate(await response.arrayBuffer())
  })())
}
