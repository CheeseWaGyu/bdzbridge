import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  ApiError, defaultDevice, deviceHeading, deviceListErrorText, emptyListText,
  MUSE_CREATED_LABEL, sortTvRecordings, sortTvReservations, tvOverlapLabel,
  tvQualityLabel, tvReadVia, tvRecordingFacts, tvRecordingStatusLabel,
  tvRepeatLabel, tvReservationFacts, tvStorageText, canRecordOnKj, KJ_PROPOSAL_NOTE, tvCreateProposalBody,
} from '../src/api.js'

test('a list heading names its machine, BDZ or KJ television', () => {
  assert.equal(deviceHeading('bdz', 'reservations'), 'BDZ（EW510）の予約')
  assert.equal(deviceHeading('kj', 'reservations'), 'KJテレビ（49X8500C）の予約')
  assert.equal(deviceHeading('bdz', 'recordings'), 'BDZ（EW510）の録画')
  assert.equal(deviceHeading('kj', 'recordings'), 'KJテレビ（49X8500C）の録画')
})

test('without a token a list opens on the KJ side; with one the saved choice stands', () => {
  assert.equal(defaultDevice(false, 'bdz'), 'kj')
  assert.equal(defaultDevice(false, null), 'kj')
  assert.equal(defaultDevice(true, 'kj'), 'kj')
  assert.equal(defaultDevice(true, 'bdz'), 'bdz')
  assert.equal(defaultDevice(true, null), 'bdz')
  assert.equal(defaultDevice(true, 'nonsense'), 'bdz')
})

test('a KJ read list goes by token when held, by the Ingress session alone when not', () => {
  assert.equal(tvReadVia(true), 'token')
  assert.equal(tvReadVia(false), 'ingress')
})

test('the Muse badge says Muse put the reservation in', () => {
  assert.equal(MUSE_CREATED_LABEL, 'Museが入れた予約')
})

test('empty and failed lists name their machine and keep the server reason', () => {
  assert.equal(emptyListText('kj', 'reservations'), 'KJテレビ（49X8500C）の予約はありません')
  assert.equal(emptyListText('bdz', 'recordings'), 'BDZ（EW510）の録画はありません')
  const unregistered = new ApiError(409, { detail: 'テレビへの登録が必要です。PWA のテレビ画面から登録してください' })
  assert.equal(deviceListErrorText('kj', 'reservations', unregistered),
    'KJテレビ（49X8500C）の予約一覧を取得できませんでした: テレビへの登録が必要です。PWA のテレビ画面から登録してください')
  const unreachable = new ApiError(502, { detail: 'テレビに接続できませんでした。テレビの電源とネットワーク接続を確かめてください' })
  assert.match(deviceListErrorText('kj', 'recordings', unreachable), /^KJテレビ（49X8500C）の録画一覧を取得できませんでした: テレビに接続できませんでした/)
  const standby = new ApiError(502, { detail: 'レコーダーがスタンバイです' })
  assert.match(deviceListErrorText('bdz', 'reservations', standby), /^BDZ（EW510）の予約一覧を取得できませんでした: レコーダーがスタンバイです/)
})

test('a KJ repeat code reads as the recorder screen names it', () => {
  assert.equal(tvRepeatLabel('1'), 'しない')
  assert.equal(tvRepeatLabel('title'), '番組名')
  assert.equal(tvRepeatLabel('d'), '毎日')
  assert.equal(tvRepeatLabel('w1'), '毎週(月)')
  assert.equal(tvRepeatLabel('w7'), '毎週(日)')
  assert.equal(tvRepeatLabel('w15'), '月−金')
  assert.equal(tvRepeatLabel('w16'), '月−土')
  // the shared enum names, as a proposal payload carries them
  assert.equal(tvRepeatLabel('none'), 'しない')
  assert.equal(tvRepeatLabel('mon-fri'), '月−金')
  assert.equal(tvRepeatLabel(null), '')
  assert.equal(tvRepeatLabel('w9'), 'w9')
})

test('a KJ quality reads as the recorder screen names the same mode', () => {
  assert.equal(tvQualityLabel('DR'), 'DR(高画質)')
  assert.equal(tvQualityLabel('SR'), 'SR(標準)')
  assert.equal(tvQualityLabel('LSR'), 'LSR')
  assert.equal(tvQualityLabel(null), '')
  assert.equal(tvQualityLabel('ZZ'), 'ZZ')
})

test('a KJ overlap says whether the reservation still records', () => {
  assert.equal(tvOverlapLabel('notOverlapped'), '')
  assert.equal(tvOverlapLabel(null), '')
  assert.equal(tvOverlapLabel('partlyOverlapped'), '一部重複')
  assert.equal(tvOverlapLabel('fullyOverlapped'), '重複（録画されません）')
  assert.equal(tvOverlapLabel('somethingElse'), '重複状態: somethingElse')
})

test('a KJ recording status is silent before it starts', () => {
  assert.equal(tvRecordingStatusLabel('notStarted'), '')
  assert.equal(tvRecordingStatusLabel(null), '')
  assert.equal(tvRecordingStatusLabel('recording'), '録画中')
  assert.equal(tvRecordingStatusLabel('alreadyRecorded'), 'alreadyRecorded')
})

test('the facts under a KJ reservation carry channel, span, repeat, quality, length', () => {
  const facts = tvReservationFacts({
    type: 'recording', channel_name: 'NHK総合', start: '2026-12-22T19:00:00+09:00',
    end: '2026-12-22T19:30:00+09:00', repeat_type: 'w2', quality: 'DR', duration_sec: 1800,
  })
  assert.match(facts, /^NHK総合 · /)
  assert.match(facts, /\d{1,2}:\d{2} 〜 \d{1,2}:\d{2}/) // start〜end, in the reader's timezone
  assert.match(facts, /毎週\(火\) · DR\(高画質\) · 30分$/)
  const reminder = tvReservationFacts({ type: 'reminder', channel_name: null, start: null, end: null, repeat_type: null, quality: null, duration_sec: 0 })
  assert.equal(reminder, '視聴予約')
})

test('the facts under a KJ recording carry channel, length and size', () => {
  assert.equal(tvRecordingFacts({ channel_name: 'テレビ朝日', duration_sec: 3600, size_mb: 4200 }),
    'テレビ朝日 · 60分 · 4.2 GB')
  // no usable size from the television: the size is left out, not shown as zero
  assert.equal(tvRecordingFacts({ channel_name: 'テレビ朝日', duration_sec: 1800, size_mb: null }),
    'テレビ朝日 · 30分')
})

test('KJ reservations sort soonest first and recordings newest first, input untouched', () => {
  const reservations = [{ id: 'b', start: '2026-12-23T19:00:00+09:00' }, { id: 'a', start: '2026-12-22T19:00:00+09:00' }]
  assert.deepEqual(sortTvReservations(reservations).map((r) => r.id), ['a', 'b'])
  assert.deepEqual(reservations.map((r) => r.id), ['b', 'a'])
  const recordings = [{ uri: 'old', start: '2026-12-20T19:00:00+09:00' }, { uri: 'new', start: '2026-12-22T19:00:00+09:00' }]
  assert.deepEqual(sortTvRecordings(recordings).map((r) => r.uri), ['new', 'old'])
})

test('the KJ storage summary names the disk, or why there is no figure', () => {
  assert.equal(tvStorageText(null), '')
  assert.match(tvStorageText({ supported: false, mounted: false }), /空き容量を返しませんでした/)
  assert.match(tvStorageText({ supported: true, mounted: false }), /録画用USB HDDが接続されていません/)
  assert.equal(tvStorageText({ supported: true, mounted: true, free_bytes: 500e9, total_bytes: 2e12 }),
    'KJテレビ（49X8500C）の録画用USB HDD: 残り 500.0 GB / 全体 2.00 TB')
  assert.equal(tvStorageText({ supported: true, mounted: true, free_mb: 4200, total_mb: null }),
    'KJテレビ（49X8500C）の録画用USB HDD: 残り 4.2 GB')
  assert.match(tvStorageText({ supported: true, mounted: true, free_bytes: null, free_mb: null }), /分かりませんでした/)
})

test('the guide offers the KJ television only for terrestrial programmes', () => {
  assert.equal(canRecordOnKj({ broadcasting: 'td' }), true)
  assert.equal(canRecordOnKj({ broadcasting: 'bs' }), false)
  assert.equal(canRecordOnKj(null), false)
})

test('a KJ guide reservation is a tv_create proposal in DR, never a direct write', () => {
  const program = { broadcasting: 'td', service_id: 1024, event_id: 14792,
    start: '2026-12-22T21:00:00+09:00', duration_sec: 3600, title: '番組' }
  assert.deepEqual(tvCreateProposalBody(program, 'mon'), { tv_create: {
    service_id: 1024, event_id: 14792, start: program.start, duration_sec: 3600,
    title: '番組', repeat: 'mon', quality: 'DR' } })
  assert.equal(tvCreateProposalBody(program).tv_create.repeat, 'none')
  assert.match(KJ_PROPOSAL_NOTE, /承認タブで承認/)
})
