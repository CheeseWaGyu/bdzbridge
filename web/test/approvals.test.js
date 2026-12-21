import assert from 'node:assert/strict'
import { test } from 'node:test'
import { apiDetailText, ApiError, isDeleteProposal, isTvProposal, proposalConflictText, proposalDiffs, proposalKindLabel, proposalResultText, sortProposals } from '../src/api.js'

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

const labels = {
  qualityLabel: (q) => ({ DR: 'DR', '3x': '3倍' })[q] ?? q,
  repeatLabel: (r) => ({ none: '1回のみ', weekly: '毎週' })[r] ?? r,
  destinationLabel: (d) => (d === 'USBHDD' ? 'USB HDD' : 'HDD'),
}

test('television proposal kinds name the KJ television as their target', () => {
  assert.equal(proposalKindLabel('tv_create'), 'KJテレビ新規予約')
  assert.equal(proposalKindLabel('tv_update'), 'KJテレビ予約変更')
  assert.equal(proposalKindLabel('tv_delete'), 'KJテレビ予約削除')
})

test('a proposal is a television one by kind or by payload target, and deletes are deletes on either machine', () => {
  assert.equal(isTvProposal(proposal({ kind: 'tv_create', payload: { target: 'tv' } })), true)
  assert.equal(isTvProposal(proposal({ kind: 'tv_delete', payload: {} })), true)
  assert.equal(isTvProposal(proposal({ kind: 'create', payload: { target: 'tv' } })), true)
  assert.equal(isTvProposal(proposal({ kind: 'create', payload: {} })), false)
  assert.equal(isTvProposal(proposal({ kind: 'delete' })), false)
  assert.equal(isDeleteProposal(proposal({ kind: 'delete' })), true)
  assert.equal(isDeleteProposal(proposal({ kind: 'tv_delete' })), true)
  assert.equal(isDeleteProposal(proposal({ kind: 'tv_create' })), false)
  assert.equal(isDeleteProposal(proposal({ kind: 'update' })), false)
})

test('television proposals sort with the rest, pending first', () => {
  const list = [
    proposal({ id: 'done-tv', status: 'executed', kind: 'tv_create' }),
    proposal({ id: 'pending-tv-delete', kind: 'tv_delete', expires_at: '2026-12-18T12:00:00+09:00' }),
    proposal({ id: 'pending-create', expires_at: '2026-12-19T12:00:00+09:00' }),
  ]
  assert.deepEqual(sortProposals(list).map((p) => p.id), ['pending-tv-delete', 'pending-create', 'done-tv'])
})

test('a television update diffs only repeat and quality against the television row', () => {
  // The payload's title/start/duration describe the reservation; they are not changes.
  const p = proposal({ kind: 'tv_update',
    payload: { target: 'tv', title: '番組A', start: '2026-12-22T21:00:00+09:00', duration_sec: 3600,
      service_name: 'NHK', repeat: 'weekly', quality: null },
    target_snapshot: { title: '番組A', channel_name: 'NHK', start: '2026-12-22T21:00:00+09:00',
      duration_sec: 3600, repeat_type: 'none', quality: 'DR' } })
  assert.deepEqual(proposalDiffs(p, labels), [{ label: '毎回録画', before: '1回のみ', after: '毎週' }])
  const q = proposal({ kind: 'tv_update',
    payload: { target: 'tv', repeat: null, quality: '3x' },
    target_snapshot: { repeat_type: 'weekly', quality: 'DR', quality_label: 'DR（高画質）' } })
  assert.deepEqual(proposalDiffs(q, labels), [{ label: '録画モード', before: 'DR（高画質）', after: '3倍' }])
})

test('a television update proposing the values already held diffs nothing', () => {
  const p = proposal({ kind: 'tv_update',
    payload: { target: 'tv', repeat: 'weekly', quality: 'DR' },
    target_snapshot: { repeat: 'weekly', quality: 'DR' } })
  assert.deepEqual(proposalDiffs(p, labels), [])
  // A row carrying labels instead of the shared enums still matches by label.
  const byLabel = proposal({ kind: 'tv_update',
    payload: { target: 'tv', repeat: 'weekly', quality: '3x' },
    target_snapshot: { repeat_type: '毎週', quality: '3倍' } })
  assert.deepEqual(proposalDiffs(byLabel, labels), [])
  assert.deepEqual(proposalDiffs(proposal({ kind: 'tv_create', payload: { repeat: 'weekly' } }), labels), [])
  assert.deepEqual(proposalDiffs(proposal({ kind: 'tv_delete', payload: {} }), labels), [])
})

test('a recorder update still diffs title, time, quality, repeat and disk', () => {
  const p = proposal({ kind: 'update',
    payload: { title: '番組B', start: '2026-12-22T22:00:00+09:00', duration_sec: 1800,
      quality: '3x', repeat: 'weekly', destination: 'USBHDD' },
    target_snapshot: { title: '番組A', start: '2026-12-22T21:00:00+09:00', duration_sec: 3600,
      quality: 'DR', repeat: 'none', destination: 'HDD' } })
  const diffs = proposalDiffs(p, labels)
  assert.deepEqual(diffs.map((d) => d.label), ['タイトル', '日時', '録画モード', '毎回録画', '録画先'])
  assert.deepEqual(diffs[0], { label: 'タイトル', before: '番組A', after: '番組B' })
  assert.deepEqual(diffs[2], { label: '録画モード', before: 'DR', after: '3倍' })
  assert.deepEqual(diffs[4], { label: '録画先', before: 'HDD', after: 'USB HDD' })
  const unchanged = proposal({ kind: 'update', payload: { quality: null, repeat: 'none' },
    target_snapshot: { quality: 'DR', repeat: 'none' } })
  assert.deepEqual(proposalDiffs(unchanged, labels), [])
})

test('a conflicting television row is listed with its channel, span, repeat and quality', () => {
  const row = { title: '番組A', channel_name: 'NHK', start: '2026-12-22T21:00:00+09:00',
    duration_sec: 3600, repeat_type: 'weekly', quality: 'DR', muse_created: true }
  const text = proposalConflictText(row, labels)
  assert.match(text, /^番組A　NHK　/)
  assert.match(text, /毎週 · DR · Muse作成$/)
  const bare = proposalConflictText({ title: null, service_name: 'Eテレ', start: '2026-12-22T21:00:00+09:00', end: '2026-12-22T22:00:00+09:00' }, labels)
  assert.match(bare, /^\(タイトルなし\)　Eテレ　/)
})

test('an executed television proposal names the KJ television in its result', () => {
  const deleted = proposal({ kind: 'tv_delete', status: 'executed', payload: { target: 'tv' },
    result: { deleted_reservation: { title: '番組A', start: '2026-12-22T21:00:00+09:00' } } })
  assert.match(proposalResultText(deleted), /^実行結果：KJテレビの予約を削除しました（番組A /)
  const created = proposal({ kind: 'tv_create', status: 'executed', payload: { target: 'tv' },
    result: { reservation: { title: '番組B', start: '2026-12-22T21:00:00+09:00' } } })
  assert.match(proposalResultText(created), /^実行結果：KJテレビ：番組B /)
  const failed = proposal({ kind: 'tv_update', status: 'failed', payload: { target: 'tv' },
    result: { error: 'テレビに届きませんでした' } })
  assert.equal(proposalResultText(failed), 'テレビに届きませんでした')
})
