'use strict'
const assert = require('node:assert/strict')
const { parse, catalog, outcome, argumentsFor, invocation } = require('./validate.cjs')
const ui = require('../examples/image-search.json')
const tool = require('../examples/count.json')
const ok = require('../examples/ok.json')
const denied = require('../examples/denied.json')

catalog([ui, tool])
outcome(ok)
outcome(denied)
argumentsFor(tool.tools[0], { text: '你好🌱' })
const service = name => ({
  name, apiVersion: '0.1', version: '1.0.0', displayName: 'Example',
  inject: [], permissions: [], provides: [name + '.data.v1']
})
const a = service('org.example.a'), b = service('org.example.b')
a.inject = b.provides
catalog([a, b])
b.inject = a.provides
const call = require('../examples/call.json')
const open = require('../examples/open.json')
const opened = require('../examples/opened.json')
invocation([ui], open, opened)
invocation([tool], call, ok)
invocation([tool], require('../examples/call-b.json'), denied)
const invalid = { ...call, arguments: { extra: 'x' } }
const failure = code => ({ ...denied, callId: call.callId, error: { code, message: 'test' } })
invocation([tool], invalid, failure('INVALID_ARGS'))
invocation([], call, failure('UNAVAILABLE'))
const failures = [
  () => invocation([tool], invalid, ok),
  () => invocation([tool], invalid, failure('DENIED')),
  () => invocation([], call, failure('INVALID_ARGS')),
  () => parse('{"a":1,"\\u0061":2}'),
  () => outcome({ ...ok, value: 9007199254740992 }),
  () => invocation([tool], call, denied),
  () => invocation([tool], call, { ...ok, value: '3' }),
  () => invocation([tool], call, { ...ok, content: [] }),
  () => invocation([ui], open, { ...opened, content: ok.content }),
  () => invocation([ui], { ...open, arguments: { user: true } }),
  () => invocation([ui], { ...open, name: 'org.example.images/admin' }),
  () => invocation([tool], { ...call, scope: 'root' }),
  () => catalog([a, b]),
  () => catalog([{ ...a, provides: ['host.fake.v1'] }]),
  () => catalog([ui, ui]),
  () => catalog([{ ...ui, apiVersion: '9.0' }]),
  () => catalog([{ ...ui, script: 'not allowed' }]),
  () => catalog([{ ...ui, actions: [ui.actions[0], ui.actions[0]] }]),
  () => catalog([{ ...ui, actions: [{ ...ui.actions[0], slots: ['settings.root'] }] }]),
  () => catalog([{ ...ui, permissions: ['tools.register'] }]),
  () => catalog([{ ...tool, inject: [] }]),
  () => catalog([tool, { ...tool, name: 'org.example.other' }]),
  () => catalog([{ ...tool, tools: [{ ...tool.tools[0], name: 'run_code' }] }]),
  () => argumentsFor(tool.tools[0], {}),
  () => argumentsFor(tool.tools[0], { text: 3 }),
  () => argumentsFor(tool.tools[0], { text: 'a', extra: true }),
  () => outcome({ ...denied, value: 'leak' }),
  () => outcome({ ...ok, error: denied.error }),
  () => outcome({ ...ok, callId: '' }),
  () => outcome({ ...ok, isError: true }),
  () => outcome({ ...denied, error: { ...denied.error, code: 'NEW' } })
]
for (const reject of failures) assert.throws(reject)
console.log('PASS 10 positive cases, ' + failures.length + ' negative cases')
