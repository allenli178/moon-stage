// Minimal CDP driver for moon-stage acceptance runs. Zero dependencies
// (Node >= 22 built-in WebSocket). Talks to a browser launched separately
// with --remote-debugging-port.
//
// Usage:
//   node e2e/cdp.mjs <url> <waitMs> <preExpr> <postExpr> [mouseStepsJson]
//     - navigates to <url>, waits <waitMs> real ms.
//     - evaluates <preExpr> (may be empty string to skip),
//     - optionally dispatches mouseStepsJson via the Input domain as
//       TRUSTED events (required for browser-level hit-test testing),
//     - evaluates <postExpr> and prints its value.
//
// Requires CDP_PORT (default 9222) to serve http://127.0.0.1:$CDP_PORT/json.

const [,, url, waitMsArg, preExpr, postExpr, mouseStepsJson] = process.argv
const port = process.env.CDP_PORT ?? '9222'
if (!url || !postExpr) {
  console.error('usage: node e2e/cdp.mjs <url> <waitMs> <preExpr> <postExpr> [mouseStepsJson]')
  process.exit(2)
}

const list = await (await fetch(`http://127.0.0.1:${port}/json`)).json()
const page = list.find((t) => t.type === 'page')
if (!page) {
  console.error('no page target')
  process.exit(1)
}

const ws = new WebSocket(page.webSocketDebuggerUrl)
let nextId = 0
const pending = new Map()
const send = (method, params = {}) =>
  new Promise((resolve, reject) => {
    const mid = ++nextId
    pending.set(mid, { resolve, reject })
    ws.send(JSON.stringify({ id: mid, method, params }))
  })

ws.onmessage = (ev) => {
  const msg = JSON.parse(ev.data)
  if (msg.id && pending.has(msg.id)) {
    const { resolve, reject } = pending.get(msg.id)
    pending.delete(msg.id)
    if (msg.error) {
      reject(new Error(msg.error.message))
    } else {
      resolve(msg.result)
    }
  }
}
await new Promise((resolve, reject) => {
  ws.onopen = resolve
  ws.onerror = () => reject(new Error('ws error'))
})

await send('Page.enable')
await send('Runtime.enable')
// headless builds may ignore --window-size; emulate the viewport explicitly.
const vw = parseInt(process.env.CDP_VW ?? '0', 10)
const vh = parseInt(process.env.CDP_VH ?? '0', 10)
await send('Page.navigate', { url: url })
if (vw > 0 && vh > 0) {
  await send('Emulation.setDeviceMetricsOverride', {
    width: vw,
    height: vh,
    deviceScaleFactor: 1,
    mobile: false,
  })
}
await new Promise((r) => setTimeout(r, parseInt(waitMsArg ?? '3000', 10)))

const evaluate = async (expression) => {
  const result = await send('Runtime.evaluate', {
    expression,
    returnByValue: true,
  })
  return result.result.value
}

if (preExpr && preExpr.length > 0) {
  await evaluate(preExpr)
}

if (mouseStepsJson) {
  for (const step of JSON.parse(mouseStepsJson)) {
    await send('Input.dispatchMouseEvent', {
      type: step.type,
      x: step.x,
      y: step.y,
      button: step.button ?? 'left',
      buttons: step.type === 'pressed' ? 1 : step.type === 'moved' ? 1 : 0,
      clickCount: step.type === 'pressed' || step.type === 'released' ? 1 : 0,
      pointerType: step.pointerType ?? 'mouse',
    })
    await new Promise((r) => setTimeout(r, step.ms ?? 60))
  }
}

console.log((await evaluate(postExpr)) ?? '')
ws.close()
process.exit(0)
