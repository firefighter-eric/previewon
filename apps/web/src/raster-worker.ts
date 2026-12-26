import { adjustRGBA, type Style } from './geometry'
import { engine } from './engine'

interface Request {
  id: number
  style: Style
  image: ImageBitmap
}
self.onmessage = async ({ data: { id, style, image } }: MessageEvent<Request>) => {
  try {
    const wasm = await engine()
    const { width, height } = image
    const canvas = new OffscreenCanvas(width, height)
    const ctx = canvas.getContext('2d', { willReadFrequently: true })!
    ctx.drawImage(image, 0, 0)
    const data = ctx.getImageData(0, 0, width, height)
    const removed = adjustRGBA(wasm, data.data, width, height, style)
    ctx.putImageData(data, 0, 0)
    const bitmap = canvas.transferToImageBitmap()
    self.postMessage({ id, bitmap, removed }, { transfer: [bitmap] })
  } catch (e) {
    self.postMessage({ id, error: e instanceof Error ? e.message : '图像处理失败' })
  } finally {
    image.close()
  }
}
