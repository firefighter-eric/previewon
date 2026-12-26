import { useLayoutEffect, useRef } from 'react'
import { createPortal } from 'react-dom'
import { clamp, type Page } from './geometry'
import { onPage, paint } from './marks'
import { renderTo } from './documents'
import type { Workspace } from './workspace'

export function Loupe({ m, p }: { m: Workspace; p: Page }) {
  const sensor = useRef<HTMLDivElement>(null),
    lens = useRef<HTMLDivElement>(null),
    image = useRef<HTMLCanvasElement>(null)
  useLayoutEffect(() => {
    const host = sensor.current!,
      node = lens.current!,
      canvas = image.current!
    const source = host.parentElement!
    const f = m.frame(p),
      diameter = 196
    const px = canvas.width,
      ctx = canvas.getContext('2d')!
    let handle = 0,
      timer = 0,
      ctrl: AbortController | undefined
    let current: PointerEvent | undefined
    const update = () => {
      handle = 0
      const e = current
      if (!e) return
      const paper = source.getBoundingClientRect(),
        scale = paper.width / f.width
      const raw = source.querySelector('.raster canvas') as HTMLCanvasElement | null
      if (!raw || !raw.width) return
      const zoom = 2.4
      const left = e.clientX - paper.left,
        top = e.clientY - paper.top
      const size = diameter / zoom
      const x = left - size / 2,
        y = top - size / 2
      const lensX = clamp(e.clientX - diameter / 2, 4, innerWidth - diameter - 4)
      const lensY = clamp(
        e.clientY - diameter / 2 - (e.pointerType === 'touch' ? 84 : 0),
        4,
        innerHeight - diameter - 4,
      )
      node.style.transform = `translate3d(${lensX}px,${lensY}px,0)`
      node.hidden = false
      ctx.fillStyle = '#fff'
      ctx.fillRect(0, 0, px, px)
      ctx.drawImage(
        raw,
        (x / paper.width) * raw.width,
        (y / paper.height) * raw.height,
        (size / paper.width) * raw.width,
        (size / paper.height) * raw.height,
        0,
        0,
        px,
        px,
      )
      const drawMarks = () => {
        ctx.save()
        ctx.scale((px / size) * scale, (px / size) * scale)
        ctx.translate(-x / scale, -y / scale)
        for (const mark of p.layer.marks) paint(ctx, mark, f)
        ctx.restore()
      }
      drawMarks()
      if (x < 0 || y < 0 || x + size > paper.width || y + size > paper.height) return
      const task = new AbortController()
      ctrl = task
      timer = window.setTimeout(() => {
        const detail = document.createElement('canvas')
        detail.width = px
        detail.height = px
        const crop = onPage({ x: x / scale, y: y / scale, width: size / scale, height: size / scale }, f)
        void renderTo(detail, m.asset(p), { ...p, crop }, task.signal, true)
          .then(() => {
            if (!task.signal.aborted) {
              ctx.drawImage(detail, 0, 0)
              drawMarks()
            }
          })
          .catch(() => {})
      }, 65)
    }
    const move = (e: PointerEvent) => {
      current = e
      ctrl?.abort()
      clearTimeout(timer)
      if (!handle) handle = requestAnimationFrame(update)
    }
    const hide = () => {
      node.hidden = true
      current = undefined
      cancelAnimationFrame(handle)
      handle = 0
      ctrl?.abort()
      clearTimeout(timer)
    }
    host.addEventListener('pointerenter', move)
    host.addEventListener('pointermove', move)
    host.addEventListener('pointerleave', hide)
    window.addEventListener('scroll', hide, true)
    return () => {
      hide()
      host.removeEventListener('pointerenter', move)
      host.removeEventListener('pointermove', move)
      host.removeEventListener('pointerleave', hide)
      window.removeEventListener('scroll', hide, true)
    }
  }, [m, p])
  return (
    <>
      <div className="lens-zone" ref={sensor} onDoubleClick={() => m.toggleLoupe()} />
      {createPortal(
        <div hidden ref={lens} className="lens">
          <canvas width={392} height={392} ref={image} />
        </div>,
        document.body,
      )}
    </>
  )
}
