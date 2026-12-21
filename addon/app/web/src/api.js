// Thin client for the bdzbridge JSON API. Same origin in production; Vite proxies /api in dev.
// Requests are relative to the document, not the origin: the app is also served under a
// sub-path (Home Assistant Ingress), where an absolute /api/v1 would escape to the HA root.
const TOKEN_KEY = 'bdzbridge.token'

export function getToken() {
  return localStorage.getItem(TOKEN_KEY) || ''
}
export function setToken(t) {
  localStorage.setItem(TOKEN_KEY, t)
}

export class ApiError extends Error {
  constructor(status, body) {
    super(typeof body === 'string' ? body : body?.detail?.message || body?.detail || `HTTP ${status}`)
    this.status = status
    this.body = body
  }
}

async function request(path, { method = 'GET', body, query } = {}, headers) {
  const url = new URL('api/v1' + path, document.baseURI)
  if (query) for (const [k, v] of Object.entries(query)) if (v !== undefined && v !== null && v !== '') url.searchParams.set(k, v)
  const res = await fetch(url, {
    method,
    headers: { ...headers, ...(body ? { 'Content-Type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  })
  if (res.status === 204) return null
  const text = await res.text()
  let data = text
  try { data = JSON.parse(text) } catch { /* plain text */ }
  if (!res.ok) throw new ApiError(res.status, data)
  return data
}

export function api(path, opts = {}) {
  return request(path, opts, { Authorization: `Bearer ${getToken()}` })
}

// The approval and TV-registration endpoints take no Bearer token: they answer only through
// the Home Assistant Ingress session, so that holding a token is never enough to approve
// one's own proposal or to pair a new client with the television. The KJ television's read
// lists (GET /tv/reservations|recordings|storage) answer either way: with a token, or
// through the Ingress session alone, so the tokenless Ingress screen can show them.
export function ingressApi(path, opts = {}) {
  return request(path, opts, {})
}

// Pending proposals first, soonest to expire at the top; the rest newest first.
export function sortProposals(list) {
  const when = (p, k) => new Date(p[k] ?? 0).getTime() || 0
  return [...list].sort((a, b) => {
    const pa = a.status === 'pending', pb = b.status === 'pending'
    if (pa !== pb) return pa ? -1 : 1
    return pa ? when(a, 'expires_at') - when(b, 'expires_at') : when(b, 'created_at') - when(a, 'created_at')
  })
}

// Proposal kinds as the approval tab names them; an unknown kind is shown as the server sent it.
// The tv_* kinds act on the KJ television, not the recorder, and say so in their name.
export function proposalKindLabel(kind) {
  return {
    create: '新規予約', update: '予約変更', delete: '予約削除',
    tv_create: 'KJテレビ新規予約', tv_update: 'KJテレビ予約変更', tv_delete: 'KJテレビ予約削除',
  }[kind] ?? kind
}

// Whether a proposal acts on the KJ television: by its kind, or by the payload's target when the
// server sent one. Everything else is a recorder (BDZ) proposal.
export function isTvProposal(p) {
  return p?.payload?.target === 'tv' || (typeof p?.kind === 'string' && p.kind.startsWith('tv_'))
}

// Whether approving removes a reservation, on either machine.
export function isDeleteProposal(p) {
  return p?.kind === 'delete' || p?.kind === 'tv_delete'
}

const endOf = (start, durationSec) => new Date(new Date(start).getTime() + (durationSec ?? 0) * 1000).toISOString()

// The fields an update proposal would change, before → after; a null in the payload changes
// nothing. A recorder update may move the reservation and its disk; a KJ television update
// changes only the repeat and the quality (its payload's title/start describe the reservation,
// they are not changes). The snapshot is the current row: a television row names its repeat
// `repeat_type` and may carry raw values where the payload carries the shared enums, so a
// value counts as unchanged when either the raw value or its label already matches.
// `labels` names enum values for the reader: qualityLabel, repeatLabel, destinationLabel.
export function proposalDiffs(p, labels = {}) {
  if (p?.kind !== 'update' && p?.kind !== 'tv_update') return []
  const qualityLabel = labels.qualityLabel ?? ((q) => q)
  const repeatLabel = labels.repeatLabel ?? ((r) => r)
  const destinationLabel = labels.destinationLabel ?? ((d) => d)
  const s = p.target_snapshot ?? {}, v = p.payload ?? {}, out = []
  if (p.kind === 'update') {
    if (v.title != null && v.title !== s.title) out.push({ label: 'タイトル', before: s.title ?? '—', after: v.title })
    if (v.start != null || v.duration_sec != null) {
      const before = s.start ? fmtSpan(s.start, s.end ?? endOf(s.start, s.duration_sec)) : '—'
      const afterStart = v.start ?? s.start
      const after = afterStart ? fmtSpan(afterStart, endOf(afterStart, v.duration_sec ?? s.duration_sec)) : '—'
      if (before !== after) out.push({ label: '日時', before, after })
    }
  }
  const changed = (next, rawBefore, labelBefore, labelOf) =>
    next != null && next !== rawBefore && labelOf(next) !== rawBefore && labelOf(next) !== labelBefore
  if (changed(v.quality, s.quality, s.quality_label, qualityLabel)) {
    out.push({ label: '録画モード', before: s.quality_label ?? qualityLabel(s.quality) ?? '—', after: qualityLabel(v.quality) })
  }
  const repeatBefore = s.repeat ?? s.repeat_type
  if (changed(v.repeat, repeatBefore, s.repeat_label, repeatLabel)) {
    out.push({ label: '毎回録画', before: s.repeat_label ?? repeatLabel(repeatBefore) ?? '—', after: repeatLabel(v.repeat) })
  }
  if (p.kind === 'update' && v.destination != null && v.destination !== s.destination) {
    out.push({ label: '録画先', before: s.destination ? destinationLabel(s.destination) : '—', after: destinationLabel(v.destination) })
  }
  return out
}

// One conflicting reservation as the approval tab lists it. A television row names its channel
// `channel_name` and its repeat `repeat_type`; `muse_created` marks a reservation Muse itself
// inserted, the only kind it may later propose changing or deleting.
export function proposalConflictText(c, labels = {}) {
  const qualityLabel = labels.qualityLabel ?? ((q) => q)
  const repeatLabel = labels.repeatLabel ?? ((r) => r)
  const channel = c.service_name ?? c.channel_name ?? ''
  const span = c.start ? fmtSpan(c.start, c.end ?? endOf(c.start, c.duration_sec)) : ''
  const extra = [c.repeat_label ?? repeatLabel(c.repeat ?? c.repeat_type), c.quality_label ?? qualityLabel(c.quality),
    c.muse_created ? 'Muse作成' : ''].filter(Boolean).join(' · ')
  return [c.title ?? '(タイトルなし)', [channel, span, extra].filter(Boolean).join('　')].filter(Boolean).join('　')
}

// What an executed proposal did, for the approval tab: a delete's result names the reservation
// that is gone (`deleted_reservation`), a create/update the one now held (`reservation`).
// A television proposal's result says which machine it acted on.
export function proposalResultText(p) {
  const r = p?.result
  if (!r) return ''
  const named = (v) => [v.title, v.start ? fmtDateTime(v.start) : ''].filter(Boolean).join(' ')
  const deleted = r.deleted_reservation ?? r.deleted_tv_reservation
  const held = r.reservation ?? r.tv_reservation
  if (deleted) return isTvProposal(p)
    ? `実行結果：KJテレビの予約を削除しました（${named(deleted)}）`
    : `実行結果：予約を削除しました（${named(deleted)}）`
  if (held) return isTvProposal(p) ? `実行結果：KJテレビ：${named(held)}` : `実行結果：${named(held)}`
  return r.message ?? r.error ?? ''
}

// The television registration PIN is the 4 digits the set shows on its screen.
export const isValidTvPin = (pin) => /^\d{4}$/.test(pin ?? '')

// Headline for the TV tab from GET /tv/status: what state the registration is in.
export function tvStatusText(s) {
  if (!s) return ''
  if (s.needs_reregistration) return '再登録が必要です（テレビが保存済みの登録を受け付けなくなりました）'
  if (s.registered) return '登録済み'
  if (s.pending_pin) return 'PIN入力待ち（テレビの画面の数字を入力してください）'
  return '未登録'
}

// --- which machine a list belongs to ---------------------------------------
// Two machines hold reservations and recordings: the BDZ recorder (EW510) and the KJ
// television (49X8500C). Every list screen names its machine in the heading and offers
// this switcher, so a row is never read as the other machine's.
export const DEVICE_OPTIONS = [['bdz', 'BDZ'], ['kj', 'KJテレビ']]
export const DEVICE_NAMES = { bdz: 'BDZ（EW510）', kj: 'KJテレビ（49X8500C）' }

// The heading of a list screen: 「BDZ（EW510）の予約」「KJテレビ（49X8500C）の録画」.
export function deviceHeading(device, kind) {
  return `${DEVICE_NAMES[device] ?? device}の${kind === 'recordings' ? '録画' : '予約'}`
}

// Which machine a list screen opens on. Without a token (the Ingress screen) only the
// KJ lists can be read, so it opens there whatever was saved; with a token the saved
// choice stands, and the recorder is the default.
export function defaultDevice(hasToken, saved) {
  if (!hasToken) return 'kj'
  return saved === 'kj' || saved === 'bdz' ? saved : 'bdz'
}

// How a KJ read list is fetched: with the token when one is held (it works from
// anywhere), through the Ingress session alone when not. Never both: a presented
// Authorization header is judged as a token even beside Ingress headers.
export function tvReadVia(hasToken) {
  return hasToken ? 'token' : 'ingress'
}

// The badge on a reservation Muse itself inserted, on either machine: the only kind
// Muse may later propose changing or deleting.
export const MUSE_CREATED_LABEL = 'Museが入れた予約'

// An empty list, naming its machine so the reader knows which list is empty.
export function emptyListText(device, kind) {
  return `${deviceHeading(device, kind)}はありません`
}

// A failed list read, naming its machine and keeping the server's reason: an
// unregistered or unreachable KJ television and a BDZ in standby read differently.
export function deviceListErrorText(device, kind, e) {
  return `${deviceHeading(device, kind)}一覧を取得できませんでした: ${apiDetailText(e)}`
}

// Whether a guide programme can be reserved on the KJ television: terrestrial
// only (its station list and reservation uri are tv:isdbt), unlike the BDZ.
export function canRecordOnKj(program) {
  return program?.broadcasting === 'td'
}

// The tv_create proposal body for a guide programme. A KJ reservation from the
// guide is a proposal, never a direct write: it enters the television only when
// approved in the 承認 tab, so the ownership ledger stays truthful. Quality is
// DR, the only mode the television records in.
export function tvCreateProposalBody(program, repeat) {
  return {
    tv_create: {
      service_id: program.service_id,
      event_id: program.event_id ?? null,
      start: program.start,
      duration_sec: program.duration_sec,
      title: program.title ?? null,
      repeat: repeat ?? 'none',
      quality: 'DR',
    },
  }
}

export const KJ_PROPOSAL_NOTE = 'KJへの予約は提案として作成され、承認タブで承認すると入ります'

// The KJ television spells a repeat as the recorder's codes do, except 番組名
// (`title`, the recorder's S001); the shared enum names are accepted too, as a
// proposal payload carries those. An unknown code is shown as the television sent it.
const TV_REPEAT_LABEL = {
  1: 'しない', none: 'しない', title: '番組名', d: '毎日', daily: '毎日',
  w1: '毎週(月)', mon: '毎週(月)', w2: '毎週(火)', tue: '毎週(火)', w3: '毎週(水)', wed: '毎週(水)',
  w4: '毎週(木)', thu: '毎週(木)', w5: '毎週(金)', fri: '毎週(金)', w6: '毎週(土)', sat: '毎週(土)',
  w7: '毎週(日)', sun: '毎週(日)', w15: '月−金', 'mon-fri': '月−金', w16: '月−土', 'mon-sat': '月−土',
}
export function tvRepeatLabel(code) {
  if (code == null || code === '') return ''
  return TV_REPEAT_LABEL[code] ?? code
}

// A KJ quality as the recorder's screen names the same mode; unknown as sent.
const TV_QUALITY_LABEL = {
  DR: 'DR(高画質)', XR: 'XR', XSR: 'XSR', SR: 'SR(標準)', LSR: 'LSR', LR: 'LR', ER: 'ER',
  EER: 'EER(長時間)', '3x': '3倍', AVC: 'AVC',
}
export function tvQualityLabel(quality) {
  if (quality == null || quality === '') return ''
  return TV_QUALITY_LABEL[quality] ?? quality
}

// Why a KJ reservation will not record as listed, or '' when nothing is in its way:
// partly overlapped may still record, fully overlapped will not.
export function tvOverlapLabel(status) {
  if (status == null || status === '' || status === 'notOverlapped') return ''
  if (status === 'partlyOverlapped') return '一部重複'
  if (status === 'fullyOverlapped') return '重複（録画されません）'
  return `重複状態: ${status}`
}

// A KJ reservation's recording state, or '' before it starts.
export function tvRecordingStatusLabel(status) {
  if (status == null || status === '' || status === 'notStarted') return ''
  if (status === 'recording') return '録画中'
  return status
}

const minutesOf = (sec) => (sec ? `${Math.round(sec / 60)}分` : '')

// The facts line under a KJ reservation: channel, start〜end, repeat, quality, length.
// A reminder to watch is named as one; it records nothing.
export function tvReservationFacts(r) {
  return [
    r.type === 'reminder' ? '視聴予約' : '',
    r.channel_name ?? '',
    r.start && r.end ? fmtSpan(r.start, r.end) : '',
    tvRepeatLabel(r.repeat_type),
    tvQualityLabel(r.quality),
    minutesOf(r.duration_sec),
  ].filter(Boolean).join(' · ')
}

// The facts line under a KJ recording: channel, length, size when the television gave one.
export function tvRecordingFacts(r) {
  return [
    r.channel_name ?? '',
    minutesOf(r.duration_sec),
    r.size_mb != null ? fmtMB(r.size_mb) : '',
  ].filter(Boolean).join(' · ')
}

// KJ reservations soonest first, recordings newest first; neither mutates its input.
export function sortTvReservations(list) {
  return [...list].sort((a, b) => new Date(a.start) - new Date(b.start))
}
export function sortTvRecordings(list) {
  return [...list].sort((a, b) => new Date(b.start) - new Date(a.start))
}

// The KJ recording disk's free space, or why there is no figure: a television that
// answers neither getStorageList version (supported: false), or no disk mounted.
export function tvStorageText(storage) {
  if (!storage) return ''
  if (!storage.supported) return 'KJテレビ（49X8500C）は録画用ディスクの空き容量を返しませんでした（このテレビでは取得できません）。'
  if (!storage.mounted) return 'KJテレビ（49X8500C）に録画用USB HDDが接続されていません。'
  const free = storage.free_bytes != null ? fmtBytes(storage.free_bytes)
    : storage.free_mb != null ? fmtMB(storage.free_mb) : ''
  const total = storage.total_bytes != null ? fmtBytes(storage.total_bytes)
    : storage.total_mb != null ? fmtMB(storage.total_mb) : ''
  if (!free) return 'KJテレビ（49X8500C）の録画用USB HDDの空き容量は分かりませんでした。'
  return `KJテレビ（49X8500C）の録画用USB HDD: 残り ${free}${total ? ' / 全体 ' + total : ''}`
}

// What an error response says, for showing to the reader: a 409 from approving carries its
// reason, and any conflicting reservations, in `detail`.
export function apiDetailText(e) {
  const detail = e?.body?.detail ?? e?.message ?? String(e ?? '')
  if (typeof detail === 'string') return detail
  const lines = [detail.message || detail.reason || detail.error || `HTTP ${e?.status ?? ''}`.trim()]
  for (const c of detail.conflicts ?? []) lines.push(`重複: ${c.title ?? ''}${c.service_name ? '（' + c.service_name + '）' : ''}`)
  return lines.join('\n')
}

// Reservation lookup helpers shared by the guide and the search view.
export function reservationKey(bt, serviceId, eventId) {
  return `${bt}:${serviceId}:${eventId}`
}
export function timeKey(bt, serviceId, startIso) {
  return `${bt}:${serviceId}:${new Date(startIso).getTime()}`
}
export function indexReservations(list) {
  const byEvent = new Map()
  const byTime = new Map()
  for (const r of list) {
    if (r.event_id != null) byEvent.set(reservationKey(r.broadcasting, r.service_id, r.event_id), r)
    byTime.set(timeKey(r.broadcasting, r.service_id, r.start), r)
  }
  return { byEvent, byTime, list }
}
export const RESERVATION_NOT_LISTED = 'この予約はレコーダーの予約一覧に見つかりませんでした。一覧を更新しました。'
export const RESERVATION_CHANGED = 'レコーダー側で予約が変更されていました。一覧を更新したので、もう一度お試しください。'

// The reservation held, in the list just read: `{ row }`, or `{ why }` when it is not there to write to. The rule
// is the app's, `[Reservation].target(of:)` in RecorderKit, and docs/porting.md says why: looking by channel and
// start alone changed or deleted the recorder's own reservation of the same programme in place of one the reader
// had deleted on the recorder. An id still on the programme it was on is that reservation; on another programme,
// nothing is to be sent to it. When the id has gone, only a row by the same maker of the same programme is it, and
// none for a reservation an app made, which the recorder has not been seen to renumber.
export function reservationAgain(list, wanted) {
  const sameStart = (r) => new Date(r.start).getTime() === new Date(wanted.start).getTime()
  const row = list.find((r) => r.id === wanted.id)
  if (row) {
    const same = row.broadcasting === wanted.broadcasting && row.service_id === wanted.service_id
      && row.event_id === wanted.event_id && (wanted.event_id != null || sameStart(row))
    return same ? { row } : { why: RESERVATION_CHANGED }
  }
  const again = !wanted.created_by_app && list.find((r) => r.broadcasting === wanted.broadcasting
    && r.service_id === wanted.service_id && sameStart(r) && r.creator === wanted.creator
    && r.event_id === wanted.event_id)
  return again ? { row: again } : { why: RESERVATION_NOT_LISTED }
}

// Why a reservation cannot be changed now, or '' when it can: the server refuses the same, and the sheets offer
// no change it would refuse (`RecorderDriver.whyNot(changing:)`).
export function whyNotChanging(r, now = Date.now()) {
  if (r.recording) return '録画中の予約は変更できません。'
  return new Date(r.end).getTime() <= now ? '放送が終わった予約は変更できません。' : ''
}

export const CONDITION_NOT_LISTED = 'この条件はレコーダーのおまかせ・まる録の一覧に見つかりませんでした。レコーダーで変更された場合も含みます。一覧を更新しました。'

// Whether a condition of the recorder's is in the list just read as the screen showed it, by its id and all it was
// read with. The recorder renumbers a condition its own screen edits, so an id read a while ago can be another's.
export function conditionStillListed(list, held) {
  return list.some((r) => JSON.stringify(r) === JSON.stringify(held))
}

// The disks a recording can go to, as [id, label]: the internal disk, a USB disk that takes recordings, and `own`, the
// disk a reservation is on, which is offered even when it cannot be had so that the sheet can say where it is.
export function diskLabel(destination, status) {
  return destination === 'USBHDD' ? status?.usb?.name || 'USB HDD' : 'HDD'
}
export function diskChoices(status, own) {
  const usb = status?.usb?.mounted && status.usb.total_bytes > 0
  return ['HDD', ...(usb || own === 'USBHDD' ? ['USBHDD'] : [])].map((d) => [d, diskLabel(d, status)])
}

// A 4K wave is offered once the recorder has given a channel of it. One without 4K tuners answers for those files
// as one with them does for a file not made yet, so only what was read tells (docs/epg-format.md).
export function offersGuide(status, type) {
  return !type.endsWith('4k') || (status?.epg?.[type]?.channels ?? 0) > 0
}

export function findReservation(idx, p) {
  if (!idx) return null
  return idx.byEvent.get(reservationKey(p.broadcasting, p.service_id, p.event_id))
    || idx.byTime.get(timeKey(p.broadcasting, p.service_id, p.start)) || null
}

export const fmtTime = (iso) => new Date(iso).toLocaleTimeString('ja-JP', { hour: '2-digit', minute: '2-digit', hour12: false })
export const fmtDate = (iso) => {
  const d = new Date(iso)
  const opts = { month: 'numeric', day: 'numeric', weekday: 'short' }
  if (d.getFullYear() !== new Date().getFullYear()) opts.year = 'numeric'
  return d.toLocaleDateString('ja-JP', opts)
}
export const fmtDateTime = (iso) => `${fmtDate(iso)} ${fmtTime(iso)}`
// From the first start to the last end, the end's date left out when it is the same day.
export const fmtSpan = (from, to) => `${fmtDateTime(from)} 〜 ${(fmtDate(from) === fmtDate(to) ? fmtTime : fmtDateTime)(to)}`

// Repeat options for a programme starting at `startIso`: the weekly ones are narrowed to its own weekday.
const WEEKDAY_KEYS = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'] // index = Date#getDay()
export function repeatOptions(repeats, startIso) {
  const own = startIso ? WEEKDAY_KEYS[new Date(startIso).getDay()] : null
  return Object.entries(repeats ?? {}).filter(([k]) => !WEEKDAY_KEYS.includes(k) || k === own)
}
// A recording's size in the recorder's MB, a million bytes each, written as the recorder's own screen writes it:
// over 1000, not 1024, so that the app, the web app and the recorder agree on every figure.
export const fmtMB = (mb) => (mb / 1000).toFixed(1) + ' GB'
export const fmtBytes = (b) => (b >= 1e12 ? (b / 1e12).toFixed(2) + ' TB' : b >= 1e9 ? (b / 1e9).toFixed(1) + ' GB' : Math.round(b / 1e6) + ' MB')

// TV days run 04:00-04:00 JST. Returns YYYY-MM-DD for "today" in that sense, plus the next 7 days.
export function tvDays() {
  const now = new Date()
  const shifted = new Date(now.getTime() - 4 * 3600 * 1000)
  const days = []
  for (let i = 0; i < 8; i++) {
    const d = new Date(shifted.getFullYear(), shifted.getMonth(), shifted.getDate() + i)
    const iso = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
    days.push({ iso, label: d.toLocaleDateString('ja-JP', { month: 'numeric', day: 'numeric', weekday: 'short' }), today: i === 0 })
  }
  return days
}
