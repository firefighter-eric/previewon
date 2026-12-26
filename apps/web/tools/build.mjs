import { cpSync, mkdirSync, readdirSync, readFileSync, writeFileSync, existsSync } from 'node:fs'
import { join, dirname, resolve, relative } from 'node:path'
import { execFileSync } from 'node:child_process'
import { modules, folder, web, out, root, dependency, wasm, testing } from './modules.mjs'
const packages = JSON.parse(readFileSync(join(web, 'package.json'), 'utf8'))
for (const [pkg, expected] of Object.entries({ ...packages.dependencies, ...packages.devDependencies })) {
  if (!process.argv.includes('--check') && (pkg === 'typescript' || pkg.startsWith('@types/'))) continue
  const version = JSON.parse(readFileSync(join(folder(pkg), 'package.json'), 'utf8')).version
  if (version !== expected)
    throw Error(
      pkg +
        ' ' +
        version +
        ' does not match ' +
        expected +
        '. Select an existing module directory with NODE_PATH.',
    )
}
const esbuild = dependency('esbuild')
const pdf = folder('pdfjs-dist')
execFileSync(
  'cargo',
  [
    'build',
    '--locked',
    '--offline',
    '-p',
    'previewon-ffi',
    '--release',
    '--target',
    'wasm32-unknown-unknown',
  ],
  { cwd: root, stdio: 'inherit' },
)
if (process.argv.includes('--check')) {
  const ts = dependency('typescript')
  const paths = {}
  for (const pkg of ['react', 'react-dom']) {
    const dir = folder('@types/' + pkg)
    paths[pkg] = [join(dir, 'index.d.ts')]
    paths[pkg + '/*'] = [join(dir, '*')]
  }
  for (const name of ['pdfjs-dist', 'pdf-lib']) {
    const dir = folder(name)
    paths[name] = [join(dir, JSON.parse(readFileSync(join(dir, 'package.json'), 'utf8')).types)]
    paths[name + '/*'] = [join(dir, '*')]
  }
  const options = {
    target: ts.ScriptTarget.ES2023,
    module: ts.ModuleKind.ESNext,
    moduleResolution: ts.ModuleResolutionKind.Bundler,
    skipLibCheck: true,
    strict: true,
    noUnusedLocals: true,
    noUnusedParameters: true,
    noFallthroughCasesInSwitch: true,
    noEmit: true,
    jsx: ts.JsxEmit.ReactJSX,
    paths,
    types: [],
    allowImportingTsExtensions: true,
    lib: ['lib.dom.d.ts', 'lib.esnext.d.ts', 'lib.dom.iterable.d.ts'],
  }
  const input = ts.sys.readDirectory(join(web, 'src'), ['.ts', '.tsx'])
  if (testing) input.push(join(web, 'tests/browser.ts'), join(web, 'tests/demo.tsx'))
  const program = ts.createProgram(input, options)
  const errors = ts.getPreEmitDiagnostics(program)
  if (errors.length) {
    console.error(
      ts.formatDiagnosticsWithColorAndContext(errors, {
        getCurrentDirectory: () => web,
        getCanonicalFileName: (n) => n,
        getNewLine: () => '\n',
      }),
    )
    process.exit(1)
  }
  console.log('Type check passed.')
}
mkdirSync(out, { recursive: true })
const result = await esbuild.build({
  absWorkingDir: web,
  nodePaths: modules,
  entryPoints: {
    main: 'src/start.tsx',
    'raster-worker': 'src/raster-worker.ts',
    ...(testing ? { browser: 'tests/browser.ts', demo: 'tests/demo.tsx' } : {}),
  },
  outdir: out,
  bundle: true,
  format: 'esm',
  splitting: true,
  platform: 'browser',
  target: ['chrome124', 'safari18', 'firefox128'],
  jsx: 'automatic',
  charset: 'utf8',
  minify: true,
  entryNames: '[name]',
  legalComments: 'linked',
  metafile: true,
  chunkNames: 'assets/[name]-[hash]',
  define: { 'process.env.NODE_ENV': '"production"' },
})
cpSync(join(web, 'public'), out, { recursive: true })
if (testing) {
  cpSync(join(web, 'tests/browser.html'), join(out, 'browser.html'))
  writeFileSync(
    join(out, 'demo.html'),
    readFileSync(join(web, 'public/index.html'), 'utf8')
      .replace('main.js', 'demo.js')
      .replace('main.css', 'demo.css'),
  )
}
cpSync(wasm, join(out, 'kernel.wasm'))
cpSync(join(pdf, 'build/pdf.worker.min.mjs'), join(out, 'pdf.worker.min.mjs'))
for (const name of ['cmaps', 'standard_fonts', 'iccs', 'wasm']) {
  if (existsSync(join(pdf, name))) cpSync(join(pdf, name), join(out, name), { recursive: true })
}
const notices = new Map()
for (const filename of Object.keys(result.metafile.inputs)) {
  if (!filename.includes('node_modules/')) continue
  let dir = dirname(resolve(web, filename))
  while (dir !== dirname(dir)) {
    const file = join(dir, 'package.json')
    if (existsSync(file)) {
      const pkg = JSON.parse(readFileSync(file, 'utf8'))
      if (pkg.name) {
        const license = readdirSync(dir).find((f) => /^licen[sc]e(\..*)?$/i.test(f))
        notices.set(
          pkg.name,
          [pkg.name, pkg.version, pkg.license, license ? readFileSync(join(dir, license), 'utf8') : ''].join(
            '\n',
          ),
        )
        break
      }
    }
    dir = dirname(dir)
  }
}
writeFileSync(join(out, 'THIRD-PARTY-NOTICES.txt'), [...notices.values()].sort().join('\n\n'))
for (const [path, info] of Object.entries(result.metafile.outputs)) {
  if (info.entryPoint) console.log(relative(root, resolve(web, path)), Math.round(info.bytes / 1024) + ' KiB')
}
if (process.argv.includes('--archive')) {
  if (testing) throw Error('The QA build cannot be archived')
  const { archive } = await import('./preview.mjs')
  archive(result.metafile.outputs, pdf)
}
