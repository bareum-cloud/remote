import { readFileSync } from 'node:fs'
import assert from 'node:assert/strict'
import test from 'node:test'
import vm from 'node:vm'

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
