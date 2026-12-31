'use strict'
const assert = require('node:assert/strict')
const navigation = require('../examples/navigation.cjs')
let opened = 0
const state = { active: true, granted: true, generation: 1, grantEpoch: 1, session: 'A', time: 0 }
const host = navigation(() => ({ ...state, expiresAt: state.time + 5 }), () => { opened++ })
const action = Object.freeze({ kind: 'action' })
const tool = Object.freeze({ kind: 'tool' })
const cached = host.open
assert.throws(() => host.onHostTap(tool), /DENIED/)
assert.throws(() => cached({}, tool), /DENIED/)
assert.throws(() => cached(host.onHostTap(action), tool), /DENIED/)
for (const change of [{ session: 'B' }, { generation: 2 }, { grantEpoch: 2 },
                      { granted: false }, { active: false }, { time: 5 }]) {
  const token = host.onHostTap(action)
  Object.assign(state, change)
  assert.throws(() => cached(token, action), /DENIED/)
  state.active = state.granted = true
}
assert.equal(opened, 0)
const gesture = host.onHostTap(action)
cached(gesture, action)
assert.throws(() => cached(gesture, action), /DENIED/)
assert.equal(opened, 1)
console.log('PASS host navigation model: action allowed once, tool, replay and stale context denied')
