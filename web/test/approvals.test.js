import assert from 'node:assert/strict'
import { test } from 'node:test'
import { apiDetailText, ApiError, proposalKindLabel, proposalResultText, sortProposals } from '../src/api.js'

const proposal = (over = {}) => ({
  id: 'p1', kind: 'create', status: 'pending',
  created_at: '2026-12-18T10:00:00+09:00', expires_at: '2026-12-19T10:00:00+09:00', ...over,
})

test('pending proposals come first, soonest to expire at the top, the rest newest first', () => {
  const list = [
    proposal({ id: 'done-old', status: 'executed', created_at: '2026-12-17T10:00:00+09:00' }),
    proposal({ id: 'pending-late', expires_at: '2026-12-20T10:00:00+09:00' }),
    proposal({ id: 'done-new', status: 'rejected', created_at: '2026-12-18T11:00:00+09:00' }),
    proposal({ id: 'pending-soon', expires_at: '2026-12-18T12:00:00+09:00' }),
  ]
  assert.deepEqual(sortProposals(list).map((p) => p.id), ['pending-soon', 'pending-late', 'done-new', 'done-old'])
  assert.equal(list[0].id, 'done-old') // the list read is left as it was
})

test('a 409 detail is shown with its reason and the conflicting reservations', () => {
  const e = new ApiError(409, { detail: { message: '競合があります', conflicts: [{ title: '番組A', service_name: 'NHK' }] } })
  assert.equal(apiDetailText(e), '競合があります\n重複: 番組A（NHK）')
  assert.equal(apiDetailText(new ApiError(409, { detail: '期限切れです' })), '期限切れです')
})

test('proposal kinds are named, delete included, an unknown kind as sent', () => {
  assert.equal(proposalKindLabel('create'), '新規予約')
  assert.equal(proposalKindLabel('update'), '予約変更')
  assert.equal(proposalKindLabel('delete'), '予約削除')
  assert.equal(proposalKindLabel('something-else'), 'something-else')
})

test('a pending delete proposal sorts with the other pending proposals', () => {
  const list = [
    proposal({ id: 'done', status: 'executed', kind: 'delete' }),
    proposal({ id: 'pending-delete', kind: 'delete', expires_at: '2026-12-18T12:00:00+09:00' }),
    proposal({ id: 'pending-create', expires_at: '2026-12-19T12:00:00+09:00' }),
  ]
  assert.deepEqual(sortProposals(list).map((p) => p.id), ['pending-delete', 'pending-create', 'done'])
})

test('an executed delete names the reservation that is gone', () => {
  const deleted = proposal({ kind: 'delete', status: 'executed',
    result: { deleted_reservation: { title: '番組A', start: '2026-12-22T21:00:00+09:00' } } })
  assert.match(proposalResultText(deleted), /^実行結果：予約を削除しました（番組A /)
  const created = proposal({ status: 'executed',
    result: { reservation: { title: '番組B', start: '2026-12-22T21:00:00+09:00' } } })
  assert.match(proposalResultText(created), /^実行結果：番組B /)
  assert.equal(proposalResultText(proposal({ result: { error: 'だめでした' } })), 'だめでした')
  assert.equal(proposalResultText(proposal()), '')
})
