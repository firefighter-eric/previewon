import { useRef, useState, type DragEvent } from 'react'
import type { Workspace } from './workspace'

const type = 'application/x-previewon-page'
export function usePageDrag(m: Workspace) {
  const source = useRef<{ id: number; epoch: number } | null>(null)
  const [target, setTarget] = useState(-1)
  const clear = () => {
    setTarget(-1)
    source.current = null
  }
  function events(index: number) {
    return {
      draggable: m.canEdit,
      onDragStart(e: DragEvent) {
        if (!m.canEdit) {
          e.preventDefault()
          return
        }
        const id = m.pages[index].id
        source.current = { id, epoch: m.epoch }
        e.dataTransfer.setData(type, String(id))
        e.dataTransfer.effectAllowed = 'move'
      },
      onDragOver(e: DragEvent) {
        if (source.current && e.dataTransfer.types.includes(type)) {
          e.preventDefault()
          e.dataTransfer.dropEffect = 'move'
          setTarget(index)
        }
      },
      onDragLeave(e: DragEvent) {
        if (!e.currentTarget.contains(e.relatedTarget as Node | null)) setTarget(-1)
      },
      onDragEnd: clear,
      onDrop(e: DragEvent) {
        const start = source.current
        clear()
        if (!start || start.epoch !== m.epoch || String(start.id) !== e.dataTransfer.getData(type)) return
        e.preventDefault()
        e.stopPropagation()
        m.move(
          m.pages.findIndex((p) => p.id === start.id),
          index,
        )
      },
    }
  }
  return { events, target }
}
