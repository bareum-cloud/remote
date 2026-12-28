import { readFileSync } from 'node:fs'
import assert from 'node:assert/strict'
import test from 'node:test'
import vm from 'node:vm'

test('자동 붙여넣기 요청에 입력을 시작한 세션을 보낸다', async () => {
  const source = readFileSync(new URL('../../../web/transfer-clipboard.js', import.meta.url), 'utf8')
  const body = source.slice(source.indexOf('export function installClipboard')).replace(/^export /, '')
  const calls = []
  const context = vm.createContext({
    window: new EventTarget(), document: new EventTarget(),
    api: async (url, method, data) => { calls.push(data); return { pasted: true } },
  })
  const install = vm.runInContext(body + '\ninstallClipboard', context)
  const current = { id: 'first' }
  const clipboard = install({ getCurrent: () => current })
  const paste = { sessionKey: current.id, interactionSeq: 1, x: 0.5, y: 0.5 }
  await clipboard.commitDroppedFiles([], paste, 1)
  assert.equal(calls[0].sessionID, 'first')
  current.id = 'second'
  await clipboard.commitDroppedFiles([], paste, 1)
  assert.equal(calls[1].paste, undefined)
  assert.equal(calls[1].sessionID, undefined)
})

test('내보낸 기기에서 재접속을 예약하지 않는다', async () => {
  const code = readFileSync(new URL('../../../web/session.js', import.meta.url), 'utf8')
  const extract = (start, end) => {
    const from = code.indexOf(start)
    const to = code.indexOf(end, from)
    assert.ok(from > 0 && to > from)
    return code.slice(from, to)
  }
  const context = vm.createContext({
    session: {}, channel: {}, current: null, suppressAutoReconnect: false,
    ov: () => null, getDisplay: () => true, t: key => key,
    stopSession: opts => { assert.equal(opts.deleteRemote, false); context.current = null },
  })
  context.current = context.session
  vm.runInContext(extract('function scheduleAutoReconnect', 'function clearFirstFrameWatchdog') +
                  extract('const directionSwitched =', 'const stream = new MediaStream()'), context)
  await context.channel.onmessage({ data: 'session-replaced' })
  assert.equal(context.current, null)
  assert.equal(context.scheduleAutoReconnect('closed'), false)
})
