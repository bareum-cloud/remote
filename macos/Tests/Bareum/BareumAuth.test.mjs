import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { runInNewContext } from 'node:vm';

const source = readFileSync(new URL('../../../web/panels.js', import.meta.url), 'utf8');
const code = source.slice(source.indexOf('  const authCells'), source.indexOf('  const unlockForm'));
for (const status of [401, 429, 200]) {
  test('접속 응답 ' + status + ' 뒤 안내', async () => {
    const cells = Array.from({ length: 6 }, () => ({
      value: 'X', addEventListener() {}, setAttribute() {}, focus() {},
    }));
    const error = { hidden: true };
    const messages = [];
    const form = {
      querySelectorAll: () => cells, reset() {},
      classList: { toggle(key, value) { form[key] = value; } },
    };
    runInNewContext(code, {
      authForm: form, $: () => error, t: key => key, setTimeout() {}, onLanguageChange() {},
      showConnection: key => messages.push(key),
      api: async () => { if (status !== 200) throw { status }; },
      load: async () => { throw new Error('offline'); },
    });
    await form.onsubmit({ preventDefault() {} });
    assert.equal(form.pending, false);
    if (status === 401) assert.equal(form.invalid, true);
    if (status === 429) {
      assert.equal(form.invalid, false);
      assert.equal(error.hidden, false);
      assert.equal(error.textContent, 'unlock.limited');
    }
    if (status === 200) assert.equal(messages.at(-1), 'conn.failed');
  });
}
