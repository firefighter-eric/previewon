import { adjustRGBA, type Style } from './geometry'
import { engine } from './engine'
interface Result {
  bitmap: ImageBitmap
  removed: number
}
let worker: Worker | undefined
let serial = 0
const jobs = new Map<number, { resolve: (r: Result) => void; reject: (e: unknown) => void }>()

async function processImage(image: ImageBitmap, style: Style): Promise<Result> {
  if (
    typeof Worker === 'undefined' ||
    typeof OffscreenCanvas === 'undefined' ||
    !OffscreenCanvas.prototype.transferToImageBitmap
  ) {
    try {
      const w = image.width,
        h = image.height
      const scratch = document.createElement('canvas')
      scratch.width = w
      scratch.height = h
      const ctx = scratch.getContext('2d', { willReadFrequently: true })!
      ctx.drawImage(image, 0, 0)
      const data = ctx.getImageData(0, 0, w, h)
      const removed = adjustRGBA(await engine(), data.data, w, h, style)
      ctx.putImageData(data, 0, 0)
      return { bitmap: await createImageBitmap(scratch), removed }
    } finally {
      image.close()
    }
  }
  if (!worker) {
    worker = new Worker(new URL('./raster-worker.js', document.baseURI), {
      type: 'module',
      name: 'PreviewOn · Rust',
    })
    worker.onmessage = ({ data }) => {
      const entry = jobs.get(data.id)
      jobs.delete(data.id)
      if (!entry) {
        data.bitmap?.close()
        return
      }
      if (data.error) entry.reject(Error(data.error))
      else entry.resolve(data)
    }
    worker.onerror = () => {
      for (const entry of jobs.values()) entry.reject(Error('图像处理任务中断'))
      jobs.clear()
      worker?.terminate()
      worker = undefined
    }
  }
  return new Promise((resolve, reject) => {
    const id = serial++
    jobs.set(id, { resolve, reject })
    try {
      worker!.postMessage({ image, style, id }, [image])
    } catch (e) {
      jobs.delete(id)
      image.close()
      reject(e)
    }
  })
}

export function adjusted(style: Style) {
  return (
    style.background !== 0 ||
    style.exposure !== 0 ||
    style.brightness !== 0 ||
    style.contrast !== 0 ||
    style.saturation !== 0 ||
    style.warmth !== 0 ||
    style.sharpness !== 0
  )
}

// A slider can issue dozens of requests per second. Queue just the work,
// not decoded bitmaps, and skip superseded previews before resizing.
let serialImages: Promise<void> = Promise.resolve()
export function filtered(image: ImageBitmap, style: Style, scale: number, signal: AbortSignal) {
  if (!adjusted(style)) return Promise.resolve(image)
  const result = serialImages.then(async () => {
    signal.throwIfAborted()
    const resize = Math.min(1, scale)
    const w = Math.max(1, Math.round(image.width * resize))
    const h = Math.max(1, Math.round(image.height * resize))
    const source = await createImageBitmap(image, { resizeWidth: w, resizeHeight: h, resizeQuality: 'high' })
    if (signal.aborted) {
      source.close()
      signal.throwIfAborted()
    }
    const { bitmap } = await processImage(source, style)
    if (signal.aborted) {
      bitmap.close()
      signal.throwIfAborted()
    }
    return bitmap
  })
  serialImages = result.then(
    () => {},
    () => {},
  )
  return result
}
