import assert from 'node:assert/strict'
import { test } from 'node:test'
import { isValidTvPin, tvStatusText } from '../src/api.js'

test('a TV PIN is exactly the 4 digits the set shows', () => {
  assert.equal(isValidTvPin('1234'), true)
  assert.equal(isValidTvPin('0000'), true)
  assert.equal(isValidTvPin('123'), false)
  assert.equal(isValidTvPin('12345'), false)
  assert.equal(isValidTvPin('12a4'), false)
  assert.equal(isValidTvPin(''), false)
  assert.equal(isValidTvPin(null), false)
})

test('the TV status headline says what state the registration is in', () => {
  assert.equal(tvStatusText(null), '')
  assert.equal(tvStatusText({ registered: false, pending_pin: false, needs_reregistration: false }), '未登録')
  assert.match(tvStatusText({ registered: false, pending_pin: true, needs_reregistration: false }), /^PIN入力待ち/)
  assert.equal(tvStatusText({ registered: true, pending_pin: false, needs_reregistration: false }), '登録済み')
  // a refused cookie outranks the stored registration it belongs to
  assert.match(tvStatusText({ registered: true, pending_pin: false, needs_reregistration: true }), /^再登録が必要です/)
})
