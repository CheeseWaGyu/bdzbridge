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
// one's own proposal or to pair a new client with the television.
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
export function proposalKindLabel(kind) {
  return { create: '新規予約', update: '予約変更', delete: '予約削除' }[kind] ?? kind
}

// What an executed proposal did, for the approval tab: a delete's result names the reservation
// that is gone (`deleted_reservation`), a create/update the one now held (`reservation`).
export function proposalResultText(p) {
  const r = p?.result
  if (!r) return ''
  const named = (v) => [v.title, v.start ? fmtDateTime(v.start) : ''].filter(Boolean).join(' ')
  if (r.deleted_reservation) return `実行結果：予約を削除しました（${named(r.deleted_reservation)}）`
  if (r.reservation) return `実行結果：${named(r.reservation)}`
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
