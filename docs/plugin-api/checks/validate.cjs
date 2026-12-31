'use strict'
const { readFileSync } = require('node:fs')
const Ajv = require('ajv/dist/2020')
const ajv = new Ajv({ strict: true, strictRequired: false, ownProperties: true })
const pluginShape = ajv.compile(require('../schemas/plugin.schema.json'))
const callShape = ajv.compile(require('../schemas/call.schema.json'))
const outcomeShape = ajv.compile(require('../schemas/outcome.schema.json'))

function assertShape(validate, data) {
  if (!validate(data)) throw new Error(ajv.errorsText(validate.errors))
}

// JSON.parse alone silently discards earlier duplicate keys. Scan validated
// tokens once more, decoding escapes so "a" and "\\u0061" are the same key.
function parse(text) {
  const value = JSON.parse(text)
  const stack = []
  for (const [token] of text.matchAll(/"(?:[^"\\]|\\.)*"\s*:?|[{}]/gu)) {
    if (token === '{') stack.push(new Set())
    else if (token === '}') stack.pop()
    else if (token.endsWith(':')) claim(stack.at(-1), JSON.parse(token.slice(0, -1)))
  }
  return value
}

function checkNumber(n) {
  if (typeof n === 'number' && (!Number.isFinite(n) || (Number.isInteger(n) && !Number.isSafeInteger(n))))
    throw new Error('number outside mobile range')
}

function claim(seen, key) {
  if (seen.has(key)) throw new Error('duplicate: ' + key)
  seen.add(key)
}

// Check a single target catalog. External host services are resolved at activation.
function catalog(plugins) {
  const names = new Set(), tools = new Set(), providers = new Map()
  for (const p of plugins) {
    assertShape(pluginShape, p)
    claim(names, p.name)
    const actions = new Set()
    for (const a of p.actions ?? []) claim(actions, a.id)
    if (Boolean(p.actions) !== p.permissions.includes('ui.present'))
      throw new Error('actions require exactly ui.present')
    if (Boolean(p.tools) !== p.permissions.includes('tools.register') ||
        Boolean(p.tools) !== p.inject.includes('tools'))
      throw new Error('tool contribution, inject and permission must agree')
    for (const tool of p.tools ?? []) {
      if (tool.name === 'run_code') throw new Error('reserved tool')
      claim(tools, tool.name)
    }
    for (const key of p.provides ?? []) {
      if (!key.startsWith(p.name + '.') || key.startsWith('host.') || key === 'tools')
        throw new Error('invalid provider namespace')
      if (providers.has(key)) throw new Error('duplicate provider')
      providers.set(key, p)
    }
  }
  const path = new Set(), done = new Set()
  function visit(p) {
    if (!p || done.has(p)) return
    if (path.has(p)) throw new Error('dependency cycle: ' + p.name)
    path.add(p)
    for (const key of p.inject) visit(providers.get(key))
    path.delete(p)
    done.add(p)
  }
  plugins.forEach(visit)
}

function outcome(data) { assertShape(outcomeShape, data); checkNumber(data.value) }

// Keep the mobile subset closed even when the upstream DSL accepts extra keys.
function argumentsFor(tool, args) {
  const properties = {}, required = []
  Object.values(args).forEach(checkNumber)
  for (const [key, param] of Object.entries(tool.parameters)) {
    properties[key] = { type: param.type }
    if (param.required) required.push(key)
  }
  assertShape(ajv.compile({ type: 'object', properties, required, additionalProperties: false }), args)
}

function invocation(plugins, call, result) {
  catalog(plugins)
  assertShape(callShape, call)
  let tool, rejection
  if (call.kind === 'tool') {
    tool = plugins.flatMap(p => p.tools ?? []).find(t => t.name === call.name)
    if (!tool) rejection = 'UNAVAILABLE'
    else {
      try { argumentsFor(tool, call.arguments) }
      catch { rejection = 'INVALID_ARGS' }
    }
  } else if (!plugins.some(p => p.actions?.some(a => p.name + '/' + a.id === call.name))) {
    rejection = 'UNAVAILABLE'
  }
  if (rejection && result?.error?.code !== rejection) throw new Error(rejection)
  if (result === undefined) return
  outcome(result)
  if (result.callId !== call.callId) throw new Error('callId mismatch')
  if (call.kind === 'tool') {
    if (result.content.length !== 1) throw new Error('missing rendered text')
    if (!result.isError) assertShape(ajv.compile(tool.output.schema), result.value)
  } else if (result.content.length || (!result.isError && result.value !== null)) {
    throw new Error('action cannot produce model content or value')
  }
}

module.exports = { parse, catalog, outcome, argumentsFor, invocation }
if (require.main === module) {
  try {
    const [kind, ...paths] = process.argv.slice(2)
    if (!paths.length || !['plugin', 'outcome', 'pair'].includes(kind))
      throw new Error('Usage: node checks/validate.cjs plugin|outcome FILE ... or pair PLUGIN CALL RESULT')
    const items = paths.map(p => parse(new TextDecoder('utf-8', { fatal: true }).decode(readFileSync(p))))
    if (kind === 'plugin') catalog(items)
    else if (kind === 'pair') {
      if (items.length !== 3) throw new Error('expected PLUGIN CALL RESULT')
      invocation([items[0]], items[1], items[2])
    } else items.forEach(outcome)
    console.log('PASS ' + kind + ' × ' + items.length)
  } catch (e) {
    console.error(e.message)
    process.exitCode = 1
  }
}
