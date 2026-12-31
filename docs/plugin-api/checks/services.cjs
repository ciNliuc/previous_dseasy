'use strict'
const assert = require('node:assert/strict')
const { Context, Service } = require('@deepseek-ai/cordis')

// Two providers for the same narrow interface. The consumer only knows the key.
class Original extends Service {
  constructor(ctx) { super(ctx, 'demoCatalog') }
  title() { return 'first' }
}
class Replacement extends Service {
  constructor(ctx) { super(ctx, 'demoCatalog') }
  title() { return 'second' }
}

async function main() {
  const root = new Context()
  const log = []
  try {
    const consumer = root.plugin({
      name: 'catalog-client',
      inject: ['demoCatalog'],
      apply(ctx) {
        const title = ctx.demoCatalog.title()
        ctx.effect(() => {
          log.push(title)
          return () => log.push('-' + title)
        })
      }
    })
    assert.deepEqual(log, [])
    const provider = root.plugin(Original)
    await provider
    await consumer
    assert.deepEqual(log, ['first'])
    await provider.dispose()
    assert.deepEqual(log, ['first', '-first'])
    await root.plugin(Replacement)
    await consumer
    assert.deepEqual(log, ['first', '-first', 'second'])
  } finally {
    await root.fiber.dispose()
  }
  assert.deepEqual(log, ['first', '-first', 'second', '-second'])
  console.log('PASS Cordis provider replacement and effect cleanup')
}
main().catch(e => { console.error(e); process.exitCode = 1 })
