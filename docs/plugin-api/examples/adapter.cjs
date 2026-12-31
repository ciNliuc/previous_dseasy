'use strict'
// Reference adapter for the pure counter only. Real hosts own grants, deadlines,
// per-session scope, side-effect checks, and the association with provider IDs.
const { invocation } = require('../checks/validate.cjs')
const plugin = require('./count.json')
const reasons = {
  DENIED: '未获授权。',
  INVALID_ARGS: '参数无效。',
  CANCELLED: '调用已取消。',
  UNAVAILABLE: '工具不可用。',
  INTERNAL: '调用失败。'
}

function failure(callId, code) {
  const text = reasons[code]
  return {
    apiVersion: '0.1', callId, isError: true,
    error: { code, message: code === 'DENIED' ? '本次调用未获授权。' : text },
    content: [{ type: 'text', text }]
  }
}

function project(callId, raw, policyDenied) {
  if (policyDenied) return failure(callId, 'DENIED')
  if (raw.isError) {
    const code = raw.error.info?.code
    if (code === 'INVALID_ARGS') return failure(callId, 'INVALID_ARGS')
    if (code === 'ABORTED_BEFORE_DISPATCH' || code === 'ABORTED')
      return failure(callId, 'CANCELLED')
    return failure(callId, 'INTERNAL')
  }
  return { apiVersion: '0.1', callId, isError: false, value: raw.value, content: raw.content }
}

async function invoke(call, signal, dispatch, wasDenied) {
  try {
    invocation([plugin], call)
  } catch (e) {
    if (e.message !== 'INVALID_ARGS' && e.message !== 'UNAVAILABLE') throw e
    const result = failure(call.callId, e.message)
    invocation([plugin], call, result)
    return result
  }
  const raw = await dispatch({ name: call.name, callId: call.callId, arguments: call.arguments, signal })
  const result = project(call.callId, raw, wasDenied(call.callId))
  invocation([plugin], call, result)
  return result
}
module.exports = { invoke, project }
