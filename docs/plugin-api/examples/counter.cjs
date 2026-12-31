'use strict'
// Desktop reference only. The phone binds an audited, compiled implementation.
const { defineTool } = require('@deepseek-ai/dsh-tools')
const manifest = require('./count.json')
const spec = manifest.tools[0]
module.exports = {
  name: manifest.name,
  inject: manifest.inject,
  apply(ctx) {
    ctx.tools.register(defineTool({
      ...spec,
      output: {
        schema: spec.output.schema,
        render: (_args, value) => [{ type: 'text', text: String(value) }]
      },
      async execute(args, exec) {
        exec.signal.throwIfAborted()
        return Array.from(args.text).length
      }
    }))
  }
}
