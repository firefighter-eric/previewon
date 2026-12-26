import { createServer } from 'node:http'
import { createReadStream, statSync, realpathSync } from 'node:fs'
import { join, extname, sep } from 'node:path'

export function serve(directory, defaultPort = 4177) {
  const out = realpathSync(directory)
  const port = Number(process.env.PORT || defaultPort)
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw Error('PORT must be an integer in 1–65535')
  const types = {
    '.js': 'text/javascript',
    '.mjs': 'text/javascript',
    '.css': 'text/css',
    '.html': 'text/html;charset=utf-8',
    '.pdf': 'application/pdf',
    '.wasm': 'application/wasm',
    '.svg': 'image/svg+xml',
    '.png': 'image/png',
    '.txt': 'text/plain;charset=utf-8',
  }
  const server = createServer((request, response) => {
    const fail = (code) => {
      response.writeHead(code)
      response.end()
    }
    if (!['GET', 'HEAD'].includes(request.method)) return fail(405)
    if (!['localhost', '127.0.0.1'].some((host) => request.headers.host === host + ':' + port))
      return fail(403)
    try {
      const url = new URL(request.url, 'http://localhost')
      const file = realpathSync(
        join(out, decodeURIComponent(url.pathname === '/' ? '/index.html' : url.pathname)),
      )
      if (!file.startsWith(out + sep)) return fail(403)
      const info = statSync(file)
      if (!info.isFile()) return fail(404)
      response.writeHead(200, {
        'Content-Type': types[extname(file)] || 'application/octet-stream',
        'Cache-Control': 'no-store',
        'Content-Length': info.size,
        'X-Content-Type-Options': 'nosniff',
        'Referrer-Policy': 'no-referrer',
        'X-Frame-Options': 'SAMEORIGIN',
        'Cross-Origin-Resource-Policy': 'same-origin',
      })
      if (request.method === 'HEAD') {
        response.end()
        return
      }
      createReadStream(file)
        .on('error', () => response.destroy())
        .pipe(response)
    } catch {
      return fail(404)
    }
  })
  server.on('error', (error) => {
    if (error.code !== 'EADDRINUSE') throw error
    console.error('本机端口 ' + port + ' 已在使用。可以停止已有服务，或用 PORT 指定其他端口。')
    process.exitCode = 1
  })
  server.listen(port, '127.0.0.1', () => console.log('PreviewOn  http://127.0.0.1:' + port + '/'))

  return server
}
