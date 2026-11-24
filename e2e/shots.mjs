// Captures README assets from a running demo server + headless Chrome.
//
//   python3 -m http.server 8765 --bind 127.0.0.1 &
//   google-chrome --headless=new --remote-debugging-port=9333 about:blank &
//   node e2e/shots.mjs
//   python3 e2e/make_gif.py
//
// Writes docs/assets/kanban.png, docs/assets/camera.png and PNG frames in
// /tmp/moonstage-frames (assembled into docs/assets/kanban.gif).
import { writeFileSync, mkdirSync } from 'node:fs'
const port = process.env.CDP_PORT ?? '9333'
const base = process.env.BASE_URL ?? 'http://127.0.0.1:8765'
const outDir = process.env.OUT_DIR ?? 'docs/assets'
const frameDir = '/tmp/moonstage-frames'
mkdirSync(frameDir, { recursive: true })

const list = await (await fetch(`http://127.0.0.1:${port}/json`)).json()
const page = list.find((t) => t.type === 'page')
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
await new Promise((res, rej) => { ws.onopen = res; ws.onerror = () => rej(new Error('ws')) })
await send('Page.enable')
await send('Runtime.enable')

const setMetrics = (dpr, w, h) =>
  send('Emulation.setDeviceMetricsOverride', {
    width: w,
    height: h,
    deviceScaleFactor: dpr,
    mobile: false,
  })
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const evalJs = async (expression) =>
  (await send('Runtime.evaluate', { expression, returnByValue: true })).result.value

const shot = async (path, clip, scale = 2) => {
  const res = await send('Page.captureScreenshot', {
    format: 'png',
    ...(clip ? { clip: { ...clip, scale } } : {}),
  })
  writeFileSync(path, Buffer.from(res.data, 'base64'))
}

await setMetrics(2, 1000, 900)
await send('Page.navigate', { url: `${base}/cmd/kanban/index.html` })
await sleep(2200)
const board = await evalJs(
  "(() => { const r = document.getElementById('board-wrap').getBoundingClientRect(); return { x: r.left, y: r.top, width: r.width, height: r.height } })()",
)
await shot(`${outDir}/kanban.png`, board)

await send('Page.navigate', { url: `${base}/cmd/camera/index.html` })
await sleep(2200)
const cam = await evalJs(
  "(() => { const r = document.getElementById('stage').getBoundingClientRect(); return { x: r.left, y: r.top, width: r.width, height: r.height } })()",
)
await shot(`${outDir}/camera.png`, cam)

// GIF frames: zoom in, then pan right.
await setMetrics(1, 1000, 900)
await send('Page.navigate', { url: `${base}/cmd/kanban/index.html` })
await sleep(2200)
const b2 = await evalJs(
  "(() => { const r = document.getElementById('board-wrap').getBoundingClientRect(); return { x: r.left, y: r.top, width: r.width, height: r.height } })()",
)
const clip = { x: b2.x, y: b2.y, width: b2.width, height: b2.height }
let frame = 0
const grab = async () => {
  const res = await send('Page.captureScreenshot', { format: 'png', clip: { ...clip, scale: 1 } })
  writeFileSync(`${frameDir}/f${String(frame).padStart(3, '0')}.png`, Buffer.from(res.data, 'base64'))
  frame++
}
await grab()
const cdpMouse = async (type, x, y, buttons, button = 'left') =>
  send('Input.dispatchMouseEvent', {
    type,
    x,
    y,
    button,
    buttons,
    clickCount: type === 'mouseMoved' ? 0 : 1,
    pointerType: 'mouse',
  })
const boardX = b2.x
const boardY = b2.y
for (let i = 0; i < 4; i++) {
  await send('Input.dispatchMouseEvent', {
    type: 'mouseWheel',
    x: boardX + 400,
    y: boardY + 300,
    deltaX: 0,
    deltaY: -120,
  })
  await sleep(140)
  await grab()
}
// Pan by right-drag with the middle of the canvas.
const px = boardX + 520
const py = boardY + 420
await cdpMouse('mousePressed', px, py, 2, 'right')
for (let i = 1; i <= 4; i++) {
  await cdpMouse('mouseMoved', px - i * 22, py - i * 14, 2, 'right')
  await sleep(90)
  await grab()
}
await cdpMouse('mouseReleased', px - 88, py - 56, 0, 'right')
for (let i = 0; i < 3; i++) {
  await send('Input.dispatchMouseEvent', {
    type: 'mouseWheel',
    x: boardX + 340,
    y: boardY + 260,
    deltaX: 0,
    deltaY: 120,
  })
  await sleep(120)
  await grab()
}
ws.close()
console.log('frames:', frame)
