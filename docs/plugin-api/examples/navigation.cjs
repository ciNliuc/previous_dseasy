'use strict'
// Test model of host.image-search.v1. The issuer belongs to the host only.
// A gesture is bound to the exact invocation object and cannot be serialized.
module.exports = function navigation(current, openPage) {
  const tickets = new WeakMap()
  return {
    onHostTap(action) {
      if (action.kind !== 'action') throw new Error('DENIED')
      const gesture = Object.freeze({})
      tickets.set(gesture, { action, ...current() })
      return gesture
    },
    open(gesture, invocation) {
      const ticket = tickets.get(gesture)
      tickets.delete(gesture)
      const now = current()
      if (!ticket || ticket.action !== invocation || invocation.kind !== 'action' ||
          !now.active || !now.granted || !ticket.active || !ticket.granted ||
          ticket.session !== now.session || ticket.generation !== now.generation ||
          ticket.grantEpoch !== now.grantEpoch || ticket.expiresAt <= now.time)
        throw new Error('DENIED')
      return openPage()
    }
  }
}
