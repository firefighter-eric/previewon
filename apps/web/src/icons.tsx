import type { ReactNode } from 'react'
const icons: Record<string, ReactNode> = {
  play: <path fill="currentColor" stroke="none" d="M6 3.5Q6 2 8 3l13 8q1.5 1 0 2L8 21q-2 1-2-1z" />,
  pause: <path strokeWidth={4} d="M8 5v14m8-14v14" />,
  sidebar: (
    <>
      <rect x="2.5" y="4.5" width="19" height="15" rx="2.6" />
      <path d="M9 5v14M5.3 8h1M5.3 10.5h1M5.3 13h1" />
    </>
  ),
  grid: (
    <>
      <rect x="3" y="3" width="7" height="7" rx="1.4" />
      <rect x="14" y="3" width="7" height="7" rx="1.4" />
      <rect x="3" y="14" width="7" height="7" rx="1.4" />
      <rect x="14" y="14" width="7" height="7" rx="1.4" />
    </>
  ),
  left: <path d="m15.5 4-8 8 8 8" />,
  right: <path d="m8.5 4 8 8-8 8" />,
  up: <path d="m4 15 8-8 8 8" />,
  down: <path d="m4 9 8 8 8-8" />,
  search: (
    <>
      <circle cx="10" cy="10" r="6.7" />
      <path d="m15 15 6 6" strokeWidth="2.4" />
    </>
  ),
  actual: <path d="m8.4 8.6 1.9-1.7v6.2" strokeWidth="1.6" />,
  plus: <path d="M7 10h6m-3-3v6" />,
  minus: <path d="M7 10h6" />,
  highlight: (
    <>
      <path d="m5.2 14 10-10c.8-.8 1.9-1 2.8-.1l1.6 1.6c.8.8.6 1.9-.2 2.7l-10 10-5.9 1.2zM6 13l5 4m3-11 4 4M2.5 22h19" />
      <path fill="currentColor" d="m5 16 2.2 2.3-3 .6z" />
    </>
  ),
  background: (
    <>
      <rect x="1.5" y="4" width="21" height="16" rx="2" />
      <circle cx="12" cy="12" r="4.6" />
      <path d="m2 11 7-7m6 0-4 3.6M2 17l5.4-5.4M8 20l3.8-3.5M16 12.5l6-6M15 20l7-7" />
    </>
  ),
  rotate: (
    <>
      <rect x="3.5" y="7" width="12.5" height="14.5" rx="2" />
      <path d="M21 8.8c0-4-1.6-5-6.8-5m2.4-2.6-2.8 2.6 2.8 2.7" />
    </>
  ),
  form: (
    <>
      <path d="M21 13v4.5a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2v-7a2 2 0 0 1 2-2h10m1 5 1.5-3.2 5-5.1 1.2 1.2-5.2 5.1z" />
      <path strokeWidth="2.8" d="M5.5 14h.01M9.3 14h.01M13 14h.01" />
    </>
  ),
  markup: (
    <>
      <circle cx="12" cy="12" r="9.2" />
      <path d="m8.6 20.2.2-5.6L12 7.5l3.3 7.1.1 5.6m-5.9-6h5" />
    </>
  ),
  info: (
    <>
      <path d="M8.5 10.1H12v10m-3.6 0h7.2" strokeWidth="2.3" />
      <circle cx="12" cy="4.7" r="1.8" fill="currentColor" stroke="none" />
    </>
  ),
  share: (
    <path d="M8 8.4H6a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-9a2 2 0 0 0-2-2h-2M12 15V1.7m-4 4 4-4 4 4" />
  ),
  add: (
    <>
      <circle cx="12" cy="12" r="9" />
      <path d="M8.5 12h7M12 8.5v7" />
    </>
  ),
  close: <path d="M5 5l14 14M19 5 5 19" />,
  check: <path d="m4 13 5 5L20 6" />,
  more: <path strokeWidth="3.6" d="M5 12h.01M12 12h.01M19 12h.01" />,
  bookmark: <path d="M5.4 21.5V4a2 2 0 0 1 2-2h9.2a2 2 0 0 1 2 2v17.5L12 16z" />,
  select: (
    <>
      <path d="M4 5h8v4M2.5 9h11M3 13h9L6 20m2-7v6m-5-3h10M17 3h5m-2.5 0v18m-2.5 0h5" />
    </>
  ),
  pointer: <path d="m5 3 15 11-7 .5-4.6 6.7z" />,
  area: <rect x="3.5" y="3.5" width="17" height="17" rx="1.8" strokeDasharray="4 3" />,
  redact: (
    <>
      <rect x="3.5" y="3.5" width="17" height="17" rx="1.5" strokeDasharray="4 3" />
      <rect x="7" y="7" width="10" height="10" fill="currentColor" />
    </>
  ),
  sketch: (
    <>
      <path d="m8 21-2-8 6-11 6 11-2 8M12 3v10" />
      <circle cx="12" cy="14" r="1" />
    </>
  ),
  ink: (
    <path
      d="M2.5 13C9 5 15.3.5 13 5.3S1 20 6 19C9.4 18.2 17 9 19.3 10.8S13 20 16 20c1.3 0 3.4-1.6 5.6-4.3"
      strokeWidth="2.2"
    />
  ),
  shapes: (
    <>
      <circle cx="9" cy="9" r="7" />
      <rect x="10" y="10" width="12" height="12" rx="2.2" fill="var(--paper,white)" />
    </>
  ),
  rectangle: <rect x="2" y="5" width="20" height="14" rx="1.6" />,
  ellipse: <ellipse cx="12" cy="12" rx="10" ry="7.5" />,
  line: <path d="m3 21 18-18" />,
  arrow: <path d="m3 21 18-18M8 3h13v13" />,
  star: <path d="M12 2l3 6.5 7 .7-5.2 5 1.5 7L12 18l-6.3 3.2 1.5-7-5.2-5 7-.7z" />,
  polygon: <path d="m2 12 5-9h10l5 9-5 9H7z" />,
  text: (
    <>
      <rect x="3" y="4" width="18" height="16" rx="2" />
      <path d="M8.5 10V8.5h7V10M12 9v7m-2 0h4M1 12h4m14 0h4" />
    </>
  ),
  signature: (
    <path
      d="M2 14c3-8 9-16 8-9S3 23 3 17 16 6 14 12s-4 8-3 4 11-13 9-7c-1 2-5 6-1 5l3-1M2 20h19"
      strokeWidth="1.4"
    />
  ),
  note: (
    <>
      <rect x="3.5" y="4.5" width="17" height="15" rx="1.5" />
      <path d="M4 8h16M4 6h16" />
    </>
  ),
  weight: <path d="M4 6h16M4 12h16M4 13h16M4 18h16M4 19h16M4 20h16" />,
  crop: <path d="M6 2v14a2 2 0 0 0 2 2h14M2 6h14a2 2 0 0 1 2 2v14" />,
  undo: <path d="M4 9h10c5 0 7 9 0 9H9M9 4 4 9l5 5" />,
  redo: <path d="M20 9H10c-5 0-7 9 0 9h5M15 4l5 5-5 5" />,
  folder: <path d="M2 7V5a2 2 0 0 1 2-2h5l3 3h8a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V7zm1 2h18" />,
  download: <path d="M12 3v12m-5-5 5 5 5-5M3 15v5h18v-5" />,
  trash: <path d="M3 6h18M9 6V3h6v3M5 6l1 15h12l1-15M10 10v7m4-7v7" />,
  print: <path d="M6 9V3h12v6M6 17H2V9h20v8h-4M6 14h12v7H6zm12-2h1" />,
  adjust: <path d="M3 7h8m4 0h6M3 17h3m4 0h11M11 4v6h4V4zm-5 10v6h4v-6z" />,
  flip: <path d="M12 3v18M8 5v14H2zM16 5v14h6z" />,
  copy: (
    <>
      <rect x="8" y="8" width="13" height="13" rx="2" />
      <path d="M5 16H3V3h13v2" />
    </>
  ),
}
export function Icon({ name, size = 19 }: { name: string; size?: number }) {
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={['up', 'down'].includes(name) ? 3 : 1.85}
      strokeLinecap="round"
      strokeLinejoin="round"
    >
      {['actual', 'plus', 'minus'].includes(name) && icons.search}
      {icons[name]}
    </svg>
  )
}
