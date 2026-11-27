// Headless acceptance suite for moon-stage demos.
//
// Requires a Chrome/Edge already listening on CDP_PORT (started with
// --remote-debugging-port=...) and the repo served over http (BASE_URL).
//
//   python3 -m http.server 8765 --bind 127.0.0.1 &
//   google-chrome --headless=new --remote-debugging-port=9333 about:blank &
//   node e2e/accept.mjs
//
// Checks the canvas path when HTML-in-Canvas is available and always checks
// the DOM-overlay fallback, so CI stays meaningful on browsers without the
// API. Set REQUIRE_CANVAS=1 to fail instead of skipping when it is missing.

const BASE = process.env.BASE_URL ?? 'http://127.0.0.1:8765'
const port = process.env.CDP_PORT ?? '9333'
const requireCanvas = process.env.REQUIRE_CANVAS === '1'
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

const list = await (await fetch(`http://127.0.0.1:${port}/json`)).json()
const page = list.find((t) => t.type === 'page')
if (!page) {
  console.error('accept: no page target on CDP port ' + port)
  process.exit(2)
}

const ws = new WebSocket(page.webSocketDebuggerUrl)
let nextId = 0
const pending = new Map()
const send = (method, params = {}) =>
  new Promise((resolve, reject) => {
    const id = ++nextId
    pending.set(id, { resolve, reject })
    ws.send(JSON.stringify({ id, method, params }))
  })
ws.onmessage = (ev) => {
  const msg = JSON.parse(ev.data)
  if (msg.id && pending.has(msg.id)) {
    const { resolve, reject } = pending.get(msg.id)
    pending.delete(msg.id)
    msg.error ? reject(new Error(msg.error.message)) : resolve(msg.result)
  }
}
await new Promise((res, rej) => {
  ws.onopen = res
  ws.onerror = () => rej(new Error('accept: CDP websocket failed'))
})
await send('Page.enable')
await send('Runtime.enable')
let injectedScriptId = null
if (process.env.SIMULATE_NO_CANVAS === '1') {
  // Exercise the auto-fallback path on a browser that does support the API.
  const injected = await send('Page.addScriptToEvaluateOnNewDocument', {
    source:
      "try { delete HTMLCanvasElement.prototype.requestPaint; delete HTMLCanvasElement.prototype.updateElementGeometry; delete CanvasRenderingContext2D.prototype.drawElementImage } catch {}",
  })
  injectedScriptId = injected.identifier
  console.log('simulating: HTML-in-Canvas disabled')
}
await send('Emulation.setDeviceMetricsOverride', {
  width: 1000,
  height: 900,
  deviceScaleFactor: 1,
  mobile: false,
})

const evalJs = async (expression) => {
  const result = await send('Runtime.evaluate', {
    expression,
    returnByValue: true,
    awaitPromise: true,
  })
  if (result.exceptionDetails) {
    throw new Error(result.exceptionDetails.text ?? 'evaluate failed')
  }
  return result.result.value
}

const pageText = () =>
  evalJs(
    "((document.getElementById('probe')?.textContent ?? '') + ' | ' + (document.getElementById('status')?.textContent ?? ''))",
  )

const navigate = async (url, settle = 700) => {
  await send('Page.navigate', { url })
  await sleep(settle)
}

const waitFor = async (markers, timeout = 8000) => {
  const deadline = Date.now() + timeout
  let last = ''
  while (Date.now() < deadline) {
    last = await pageText()
    if (markers.every((m) => last.includes(m))) return last
    await sleep(200)
  }
  throw new Error(
    `timeout waiting for [${markers.join(', ')}]; tail="${last.slice(-360)}"`,
  )
}

const rectOf = (selector) =>
  evalJs(
    `(() => { const el = document.querySelector(${JSON.stringify(selector)}); if (!el) return null; const r = el.getBoundingClientRect(); return { x: r.left, y: r.top, w: r.width, h: r.height } })()`,
  )

const mouse = async (type, x, y) => {
  await send('Input.dispatchMouseEvent', {
    type,
    x,
    y,
    button: 'left',
    buttons: type === 'mouseReleased' ? 0 : 1,
    clickCount: type === 'mouseMoved' ? 0 : 1,
    pointerType: 'mouse',
  })
  await sleep(80)
}

const dragBy = async (x, y, dx, dy) => {
  await mouse('mouseMoved', x, y)
  await mouse('mousePressed', x, y)
  await mouse('mouseMoved', x + dx, y + dy)
  await mouse('mouseReleased', x + dx, y + dy)
}

const results = []
const check = async (name, fn) => {
  try {
    const detail = await fn()
    results.push({ name, status: 'PASS', detail })
    console.log(`PASS  ${name}${detail ? ' — ' + detail : ''}`)
  } catch (err) {
    results.push({ name, status: 'FAIL', detail: err.message })
    console.log(`FAIL  ${name} — ${err.message}`)
  }
}
const skip = (name, why) => {
  results.push({ name, status: 'SKIP', detail: why })
  console.log(`SKIP  ${name} — ${why}`)
}

await navigate(`${BASE}/cmd/kanban/index.html`)
const supportsCanvas = await evalJs(
  "(() => { try { const c = document.createElement('canvas'); const ctx = c.getContext('2d'); return typeof c.requestPaint === 'function' && typeof ctx?.drawElementImage === 'function' } catch { return false } })()",
)
console.log(`canvas backend: ${supportsCanvas ? 'available' : 'unavailable'}`)

if (!supportsCanvas && requireCanvas) {
  console.error('accept: HTML-in-Canvas unavailable and REQUIRE_CANVAS=1')
  process.exit(1)
}

const canvasChecks = [
      [
        'kanban selftest (I4/I5)',
        async () => {
          await navigate(`${BASE}/cmd/kanban/index.html?selftest=1`, 900)
          await waitFor(['i4=', 'i5=PASS', 'SELFTEST DONE'])
          return 'geometry vs derived transform + manual roundtrip'
        },
      ],
      [
        'kanban differential (canvas vs overlay)',
        async () => {
          await navigate(`${BASE}/cmd/kanban/index.html?diff=1`, 900)
          await waitFor(['diff after-drag: pass=4 fail=0', 'diff: DONE'])
          return 'pass=4 fail=0 before/after drag'
        },
      ],
      [
        'kanban size sync (I7)',
        async () => {
          await navigate(`${BASE}/cmd/kanban/index.html?sizes=1`, 900)
          await waitFor(['SIZE PASS', 'SELFTEST DONE'])
          return 'props/dest/measured agree'
        },
      ],
      [
        'whiteboard selftest',
        async () => {
          await navigate(`${BASE}/cmd/whiteboard/index.html?selftest=1`, 900)
          await waitFor(['WB SELFTEST PASS', 'WB SELFTEST DONE'])
          const text = await pageText()
          const fails = /WB SELFTEST PASS (\d+) FAIL (\d+)/.exec(text)
          if (!fails || fails[2] !== '0') {
            throw new Error(`whiteboard selftest: ${text}`)
          }
          return `pass=${fails[1]} fail=0 (drag/resize/rotate/undo/persist/camera)`
        },
      ],
      [
        'kanban rotation (I8)',
        async () => {
          await navigate(`${BASE}/cmd/kanban/index.html?rotate=1`, 900)
          await waitFor(['ROTATE PASS', 'SELFTEST DONE'])
          return 'geometry, pixels, quad hit'
        },
      ],
      [
        'kanban column drag (I14)',
        async () => {
          await navigate(`${BASE}/cmd/kanban/index.html?columns=1`, 900)
          await waitFor(['COLUMNS PASS', 'SELFTEST DONE'])
          return 'column group moved, other column fixed'
        },
      ],
      [
        'kanban camera pan/zoom (I15)',
        async () => {
          await navigate(`${BASE}/cmd/kanban/index.html?cam=1`, 900)
          await waitFor(['CAM PASS', 'SELFTEST DONE'])
          return 'right-drag pan + cursor-anchored zoom'
        },
      ],
      [
        'kanban group opacity (I19)',
        async () => {
          await navigate(`${BASE}/cmd/kanban/index.html?opacity=1`, 900)
          await waitFor(['OPACITY PASS', 'SELFTEST DONE'])
          return 'faded pixels, hit target unchanged'
        },
      ],
      [
        'kanban group visibility (I17)',
        async () => {
          await navigate(`${BASE}/cmd/kanban/index.html?hide=1`, 900)
          await waitFor(['HIDE PASS', 'SELFTEST DONE'])
          return 'hidden: no dest/hit/pixels; shown: restored'
        },
      ],
      [
        'kanban fit/reset view (I16)',
        async () => {
          await navigate(`${BASE}/cmd/kanban/index.html?fit=1`, 900)
          await waitFor(['FIT PASS', 'SELFTEST DONE'])
          return 'fit frames all cards, reset restores origin'
        },
      ],
      [
        'camera pan + zoom (I10)',
        async () => {
          await navigate(`${BASE}/cmd/camera/index.html?selftest=1`, 900)
          await waitFor(['CAMERA PASS', 'SELFTEST DONE'])
          return 'pan (40,25), zoom 1.1x at cursor'
        },
      ],
      [
        'clip group: paint + hit + native geometry (I12)',
        async () => {
          await navigate(`${BASE}/cmd/camera/index.html?clip=1`, 900)
          await waitFor(['CLIP PASS', 'SELFTEST DONE'])
          return 'pixels clipped, hit filtered, canvasClip applied'
        },
      ],
      [
        'named group transform (I11)',
        async () => {
          await navigate(`${BASE}/cmd/camera/index.html?group=1`, 900)
          await waitFor(['GROUP PASS', 'SELFTEST DONE'])
          return 'left column moved, right column fixed'
        },
      ],
      [
        'kanban trusted pierce + coords (I6)',
        async () => {
          await navigate(`${BASE}/cmd/kanban/index.html?hit=1`, 900)
          const r = await rectOf('#card6')
          if (!r) throw new Error('missing #card6')
          await mouse('mousePressed', r.x + r.w / 2, r.y + r.h / 2)
          await mouse('mouseReleased', r.x + r.w / 2, r.y + r.h / 2)
          await waitFor(['I6-COORD PASS', 'I6 PASS'])
          return 'target=input, coords inside card'
        },
      ],
      [
        'paths: grid + edges as plan ops (I22)',
        async () => {
          await navigate(`${BASE}/cmd/paths/index.html?selftest=1`, 900)
          const text = await waitFor(['PATHS PASS', 'PATHS SELFTEST DONE'])
          const m = /PATHS PASS: grid_alpha=(\d+) edge_alpha=(\d+) empty_alpha=(\d+)/.exec(text)
          if (!m) throw new Error(`paths selftest: ${text}`)
          return `grid=${m[1]} edge=${m[2]} empty=${m[3]}`
        },
      ],
      [
        'paths: drag node, edges follow (I25)',
        async () => {
          await navigate(`${BASE}/cmd/paths/index.html?drag=1`, 900)
          await waitFor(['DRAG PASS', 'PATHS SELFTEST DONE'])
          return 'node moved, its edges re-attached, unrelated edge fixed'
        },
      ],
      [
        'paths: edge hit, select, delete (I26)',
        async () => {
          await navigate(`${BASE}/cmd/paths/index.html?pathhit=1`, 900)
          const text = await waitFor(['PATHHIT PASS', 'PATHS SELFTEST DONE'])
          const m = /edge_index=(\w+) grid_index=(\w+)/.exec(text)
          if (!m) throw new Error(`path hit selftest: ${text}`)
          return 'hit_paths picks edge 3, first click selects, second deletes'
        },
      ],
      [
        'bench: split plan / execute / draw FFI (I27)',
        async () => {
          await navigate(`${BASE}/cmd/bench/index.html?n=20&split=1&run=${Date.now()}`, 900)
          const text = await waitFor(['split=1', 'BENCH DONE'])
          const line = text.split(' | ').find((s) => s.includes('split=1')) ?? ''
          const fields = Object.fromEntries(
            line.trim().split(/\s+/).map((token) => {
              const i = token.indexOf('=')
              return i < 0 ? [token, ''] : [token.slice(0, i), token.slice(i + 1)]
            }),
          )
          const numbers = [
            'avg_ms', 'plan_avg_ms', 'execute_avg_ms', 'draw_ffi_avg_ms',
            'runner_avg_ms', 'plan_p50_ms', 'execute_p50_ms', 'draw_ffi_p50_ms',
            'runner_p50_ms', 'plan_p95_ms', 'execute_p95_ms', 'draw_ffi_p95_ms',
            'runner_p95_ms',
          ]
          for (const key of numbers) {
            const value = Number(fields[key])
            const directTiming = key === 'avg_ms' || key.startsWith('plan_') || key.startsWith('draw_ffi_')
            // execute and runner subtract independent timings and may be slightly negative.
            if (!Number.isFinite(value) || (directTiming && value < 0)) {
              throw new Error(`bench split ${key}=${fields[key]}`)
            }
          }
          if (Number(fields['ffi_calls/frame']) !== 20) {
            throw new Error(`bench split ffi_calls/frame=${fields['ffi_calls/frame']}`)
          }
          const total = Number(fields.avg_ms)
          const plan = Number(fields.plan_avg_ms)
          const execute = Number(fields.execute_avg_ms)
          const ffi = Number(fields.draw_ffi_avg_ms)
          const runner = Number(fields.runner_avg_ms)
          if (Math.abs(execute - (total - plan)) > 1e-9 ||
              Math.abs(runner - (execute - ffi)) > 1e-9) {
            throw new Error(`bench split accounting: ${line}`)
          }
          await navigate(`${BASE}/cmd/bench/index.html?n=20&run=${Date.now()}`, 900)
          const plain = await waitFor(['BENCH DONE'])
          if (plain.includes('split=1') || plain.includes('plan_avg_ms=')) {
            throw new Error(`default bench unexpectedly split: ${plain}`)
          }
          await navigate(`${BASE}/cmd/bench/index.html?paths=20&split=1&run=${Date.now()}`, 900)
          const paths = await waitFor(['split supports card mode only', 'BENCH DONE'])
          if (!paths.includes('mode=paths')) {
            throw new Error(`path bench did not complete: ${paths}`)
          }
          return 'all split fields finite; 20 FFI calls/frame; default unchanged'
        },
      ],
      [
        'drag demo trusted drag',
        async () => {
          await navigate(`${BASE}/cmd/drag/index.html`, 900)
          const r = await rectOf('#stage')
          if (!r) throw new Error('missing #stage')
          await dragBy(r.x + 60, r.y + 60, 40, 25)
          await waitFor(['drag start id=0', 'to (80,65)'])
          return 'origin (40,40) -> (80,65)'
        },
      ],
]
if (supportsCanvas) {
  for (const [name, fn] of canvasChecks) await check(name, fn)
} else {
  for (const [name] of canvasChecks) skip(name, 'HTML-in-Canvas unavailable')
}

await check('fallback auto backend', async () => {
  await navigate(`${BASE}/cmd/fallback/index.html?selftest=1`, 900)
  await waitFor(['FALLBACK PASS', 'SELFTEST DONE'])
  const text = await pageText()
  const backend = /backend=(\w+)/.exec(text)?.[1] ?? '?'
  return `mount_any picked ${backend}`
})

await check('overlay clip-path (I13)', async () => {
  await navigate(`${BASE}/cmd/fallback/index.html?backend=overlay&clip=1`, 900)
  const text = await waitFor(['CLIP PASS', 'backend=overlay'])
  const path = /clip_path=([^|\n]+)/.exec(text)?.[1]?.trim() ?? ''
  if (!path.includes('polygon')) {
    throw new Error(`overlay clip-path missing: "${path}"`)
  }
  return 'clip-path polygon + hit filtering'
})

await check('overlay group opacity (I20)', async () => {
  await navigate(`${BASE}/cmd/fallback/index.html?backend=overlay&opacity=1`, 900)
  await waitFor(['OPACITY PASS', 'backend=overlay', 'SELFTEST DONE'])
  return 'CSS opacity + hit target unchanged'
})

await check('overlay group visibility (I18)', async () => {
  await navigate(`${BASE}/cmd/fallback/index.html?backend=overlay&hide=1`, 900)
  await waitFor(['HIDE PASS', 'backend=overlay', 'SELFTEST DONE'])
  return 'DOM visibility + hit filtering'
})

await check('paths: viewport culling (I23)', async () => {
  // Culling is a scheduler concern and works on both runners, so this check
  // runs even where HTML-in-Canvas is unavailable.
  await navigate(`${BASE}/cmd/paths/index.html?cull=1`, 900)
  await waitFor(['CULL PASS', 'PATHS SELFTEST DONE'])
  return 'off-screen leaf dropped and restored with geometry'
})

await check('overlay path bands (I24)', async () => {
  await navigate(`${BASE}/cmd/paths/index.html?backend=overlay&selftest=1`, 900)
  const text = await waitFor(['OVERLAY PATHS PASS', 'PATHS SELFTEST DONE'])
  const m = /bands=(\d+)/.exec(text)
  if (!m || Number(m[1]) < 1) {
    throw new Error(`overlay band canvases missing: ${text}`)
  }
  return `nodes=4/4 bands=${m[1]}`
})

await check('group paths: transforms + pixels + band order (I28)', async () => {
  const sampleGroupPath = async (overlay) => {
    await navigate(
      `${BASE}/cmd/paths/index.html?grouppaths=1${overlay ? '&backend=overlay' : ''}`,
      900,
    )
    const text = await waitFor(['GROUP PATHS PASS', 'GROUP PATHS SELFTEST DONE'])
    if (!/initial=true transform=true hidden=true shown=true opacity=true cleared=true restored=true/.test(text)) {
      throw new Error(`group path selftest: ${text}`)
    }
    return evalJs(`(() => {
      const expected = [219, 39, 119, 255]
      const pixelAt = (canvas, x, y) => {
        const r = canvas.getBoundingClientRect()
        const sx = canvas.width / r.width
        const sy = canvas.height / r.height
        return Array.from(canvas.getContext('2d').getImageData(x * sx, y * sy, 1, 1).data)
      }
      const same = (a) => a.length === 4 && a.every((v, i) => v === expected[i])
      ${overlay ? `
        const bands = Array.from(document.querySelectorAll('#overlay canvas'))
        const band = bands.find((canvas) => same(pixelAt(canvas, 400, 300)))
        const card = document.querySelector('#overlay form[data-node="2"]')
        const bandZ = band ? Number(getComputedStyle(band).zIndex) || 0 : -1
        const cardZ = card ? Number(getComputedStyle(card).zIndex) || 0 : -1
        if (!band || !card || !(card.compareDocumentPosition(band) & Node.DOCUMENT_POSITION_FOLLOWING) || bandZ < cardZ) {
          return { ok: false, bands: bands.length, bandZ, cardZ }
        }
        return { ok: true, bands: bands.length, bandZ, cardZ }
      ` : `
        const stage = document.querySelector('#stage')
        return { ok: !!stage && same(pixelAt(stage, 400, 300)) }
      `}
    })()`)
  }
  const overlay = await sampleGroupPath(true)
  if (!overlay.ok) throw new Error(`overlay group path pixel/order: ${JSON.stringify(overlay)}`)
  if (supportsCanvas) {
    const canvas = await sampleGroupPath(false)
    if (!canvas.ok) throw new Error(`canvas group path pixel: ${JSON.stringify(canvas)}`)
  }
  return `${supportsCanvas ? 'canvas + ' : ''}overlay selftest, magenta pixel over card, bands=${overlay.bands}`
})

await check('fallback forced overlay + trusted drag', async () => {
  await navigate(`${BASE}/cmd/fallback/index.html?backend=overlay`, 900)
  const r = await rectOf('#stage')
  if (!r) throw new Error('missing #stage')
  await dragBy(r.x + 60, r.y + 60, 40, 25)
  await waitFor(['backend=overlay', 'fallback: drag start id=0'])
  return 'overlay host drag'
})

if (injectedScriptId) {
  await send('Page.removeScriptToEvaluateOnNewDocument', {
    identifier: injectedScriptId,
  })
}
ws.close()
const failed = results.filter((r) => r.status === 'FAIL')
const skipped = results.filter((r) => r.status === 'SKIP')
console.log(
  `\naccept: ${results.length - failed.length - skipped.length} passed, ${failed.length} failed, ${skipped.length} skipped`,
)
process.exit(failed.length === 0 ? 0 : 1)
