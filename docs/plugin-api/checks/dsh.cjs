'use strict'
const assert = require('node:assert/strict')
const { Context } = require('@deepseek-ai/cordis')
const { ToolRuntime } = require('@deepseek-ai/dsh-tools')
const { SystemPrompt } = require('@deepseek-ai/dsh-system-prompt')
const plugin = require('../examples/counter.cjs')
const spec = require('../examples/count.json').tools[0]
const call = require('../examples/call.json')
const { invoke, project } = require('../examples/adapter.cjs')
const { outcome } = require('./validate.cjs')

async function main() {
  const ctx = new Context()
  try {
    const fiber = ctx.plugin(plugin)
    assert.equal(ctx.get('tools'), undefined)
    await ctx.plugin(SystemPrompt)
    await ctx.plugin(ToolRuntime)
    await fiber
    const [schema] = ctx.tools.schemas()
    assert.equal(schema.name, spec.name)
    assert.equal(schema.parameters.type, 'object')
    assert.deepEqual(schema.parameters.required, ['text'])
    assert.equal(schema.parameters.properties.text.type, 'string')
    let dispatched = 0
    const denied = new Set()
    const run = (req, signal = new AbortController().signal) =>
      invoke(req, signal, exec => {
        dispatched++
        return ctx.tools.execute(exec)
      }, id => denied.has(id))
    assert.deepEqual(await run(call), require('../examples/ok.json'))

    const raw = args => ctx.tools.execute({ name: spec.name, arguments: args,
      callId: 'raw_' + Object.keys(args).length, signal: new AbortController().signal })
    const invalid = project('bad', await raw({ text: 3 }), false)
    outcome(invalid)
    assert.equal(invalid.error.code, 'INVALID_ARGS')
    const extra = { ...call.arguments, extra: true }
    assert.equal((await raw(extra)).isError, false)
    const blocked = await run({ ...call, callId: 'extra', arguments: extra })
    assert.equal(blocked.error.code, 'INVALID_ARGS')
    assert.equal(dispatched, 1)
    const cancelled = await run({ ...call, callId: 'cancel' }, AbortSignal.abort())
    assert.equal(cancelled.error.code, 'CANCELLED')
    const release = ctx.tools.guard(exec => {
      denied.add(exec.callId)
      return 'internal policy detail'
    })
    assert.deepEqual(await run(require('../examples/call-b.json')), require('../examples/denied.json'))
    release()
    await fiber.dispose()
    assert.equal(ctx.tools.get(spec.name), undefined)
    const next = ctx.plugin(plugin)
    await next
    assert.equal(ctx.tools.schemas().length, 1)
    await next.dispose()
    console.log('PASS Cordis dependency, registration, schema, result, invalid args, mobile extra-field rejection, cancel, guard, cleanup, reload')
  } finally {
    await ctx.fiber.dispose()
  }
}
main().catch(e => { console.error(e); process.exitCode = 1 })
