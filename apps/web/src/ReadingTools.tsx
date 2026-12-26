import { useLayoutEffect, useRef, useState } from 'react'
import { Button } from './Menu'
import type { Workspace } from './workspace'
import { Surface } from './Surface'

export function SlideShow({ m }: { m: Workspace }) {
  const host = useRef<HTMLDivElement>(null),
    controls = useRef<HTMLDivElement>(null)
  const [playing, play] = useState(false),
    [visible, show] = useState(true)
  const [view, resize] = useState({ w: innerWidth, h: innerHeight })
  const [seconds, setSeconds] = useState(5)
  const timer = useRef(0)
  const prev = () => m.go(Math.max(m.index - 1, 0), false)
  const next = () => m.go((m.index + 1) % m.pages.length, false)
  function awake() {
    clearTimeout(timer.current)
    show(true)
    timer.current = window.setTimeout(() => show(false), 2200)
  }
  useLayoutEffect(() => {
    host.current?.focus()
    awake()
    const fullscreen = () => {
      if (!document.fullscreenElement && m.enteredFullScreen) m.endShow()
    }
    const size = () => resize({ w: innerWidth, h: innerHeight })
    document.addEventListener('fullscreenchange', fullscreen)
    window.addEventListener('resize', size)
    return () => {
      clearTimeout(timer.current)
      document.removeEventListener('fullscreenchange', fullscreen)
      window.removeEventListener('resize', size)
    }
  }, [m])
  useLayoutEffect(() => {
    if (!playing) return
    const id = window.setTimeout(() => {
      if (m.index === m.pages.length - 1) play(false)
      else next()
    }, seconds * 1000)
    return () => clearTimeout(id)
  }, [m, playing, m.index, seconds])
  const p = m.active,
    f = m.frame(p)
  const scale = Math.min(view.w / f.width, view.h / f.height)
  const w = f.width * scale,
    h = f.height * scale
  const visibleControls = visible || !playing
  return (
    <div
      className={'presentation' + (visibleControls ? '' : ' idle')}
      aria-label="幻灯片"
      role="dialog"
      aria-modal="true"
      tabIndex={-1}
      ref={host}
      onPointerMove={awake}
      onClick={(e) => {
        if (!controls.current?.contains(e.target as Node)) {
          if (e.clientX < innerWidth * 0.35) prev()
          else next()
          awake()
        }
      }}
      onKeyDown={(e) => {
        if ((e.target as HTMLElement).closest('select,button') && e.key !== 'Escape') return
        switch (e.key) {
          case 'Escape':
            m.endShow()
            break
          case 'ArrowLeft':
          case 'ArrowUp':
          case 'PageUp':
            prev()
            break
          case 'ArrowRight':
          case 'ArrowDown':
          case 'PageDown':
            next()
            break
          case 'Home':
            m.go(0, false)
            break
          case 'End':
            m.go(m.pages.length - 1, false)
            break
          case ' ':
            play(!playing)
            break
          default:
            return
        }
        e.preventDefault()
        awake()
      }}
    >
      <Surface m={m} asset={m.asset(p)} page={p} index={m.index} width={w} height={h} />
      <div ref={controls} className="playback" onFocus={awake}>
        <Button label="上一页" icon="left" disabled={!m.index} action={prev} />
        <Button
          label={playing ? '暂停' : '自动播放'}
          icon={playing ? 'pause' : 'play'}
          disabled={m.pages.length === 1}
          action={() => {
            if (m.index === m.pages.length - 1) m.go(0, false)
            play(!playing)
            host.current?.focus()
          }}
        />
        <Button label="下一页" icon="right" disabled={m.pages.length === 1} action={next} />
        <span aria-live="polite">
          {m.index + 1} / {m.pages.length}
        </span>
        <select aria-label="每页播放时长" value={seconds} onChange={(e) => setSeconds(+e.target.value)}>
          {[3, 5, 10, 20].map((n) => (
            <option value={n} key={n}>
              {n} 秒
            </option>
          ))}
        </select>
        <Button label="结束放映" icon="close" size={15} action={() => m.endShow()} />
      </div>
    </div>
  )
}
