<script>
  import { onMount } from 'svelte'
  import { apiDetailText, diskLabel, fmtDateTime, fmtSpan, ingressApi, proposalKindLabel, proposalResultText, sortProposals } from '../api.js'
  import { app, loadReservations, toast } from '../store.svelte.js'

  // Approving a proposal is the one thing the Bearer token must not do: these calls carry no
  // Authorization header and answer only through the Home Assistant Ingress session.
  let phase = $state('loading') // loading | forbidden | ready | error
  let session = $state(null)
  let proposals = $state([])
  let busyId = $state(null)
  let message = $state('')
  let error = $state('')

  const STATUS = { pending: '承認待ち', approved: '承認済み', rejected: '却下', executed: '実行済み', failed: '失敗', expired: '期限切れ' }
  const qualityLabel = (q) => app.defaults?.qualities?.[q] ?? q
  const repeatLabel = (r) => app.defaults?.repeats?.[r] ?? r
  const endOf = (start, durationSec) => new Date(new Date(start).getTime() + (durationSec ?? 0) * 1000).toISOString()
  const spanOf = (start, durationSec) => (start ? fmtSpan(start, endOf(start, durationSec)) : '')
  const channelOf = (p) => p.service_name ?? [app.defaults?.broadcastings?.[p.broadcasting] ?? p.broadcasting, p.service_id].filter((x) => x != null && x !== '').join(' ')

  async function load() {
    proposals = sortProposals(await ingressApi('/proposals'))
  }
  async function boot() {
    phase = 'loading'; error = ''
    try {
      session = await ingressApi('/proposals/approval-session')
      await load()
      phase = 'ready'
    } catch (e) {
      if (e.status === 403) { phase = 'forbidden'; return }
      error = apiDetailText(e)
      phase = 'error'
    }
  }
  onMount(boot)

  async function refresh() {
    busyId = 'refresh'; error = ''
    try { await load() } catch (e) { error = apiDetailText(e) } finally { busyId = null }
  }

  const titleOf = (p) => p.payload?.title ?? p.target_snapshot?.title ?? '(タイトルなし)'
  // The reservation a delete proposal would remove, as the snapshot holds it.
  const targetLine = (t) => [channelOf(t), t.repeat_label ?? repeatLabel(t.repeat), t.quality_label ?? qualityLabel(t.quality),
    t.destination ? '録画先 ' + diskLabel(t.destination, app.status) : ''].filter(Boolean).join(' · ')
  function summary(p) {
    const lines = [`${proposalKindLabel(p.kind)}: ${titleOf(p)}`]
    if (p.kind === 'create') lines.push(spanOf(p.payload.start, p.payload.duration_sec), channelOf(p.payload))
    if (p.kind === 'delete') {
      const t = p.target_snapshot
      if (t) lines.push(spanOf(t.start, t.duration_sec), targetLine(t))
      else lines.push(`予約ID ${p.payload.reservation_id}`)
      lines.push('承認するとこの予約が削除されます。')
    }
    for (const d of diffs(p)) lines.push(`${d.label}: ${d.before} → ${d.after}`)
    if (p.conflict_report?.conflicts?.length) lines.push(`重複する予約が ${p.conflict_report.conflicts.length} 件あります。`)
    return lines.filter(Boolean).join('\n')
  }

  // The fields an update would change, before → after; a null in the payload changes nothing.
  function diffs(p) {
    if (p.kind !== 'update') return []
    const s = p.target_snapshot ?? {}, v = p.payload ?? {}, out = []
    if (v.title != null && v.title !== s.title) out.push({ label: 'タイトル', before: s.title ?? '—', after: v.title })
    if (v.start != null || v.duration_sec != null) {
      const before = s.start ? fmtSpan(s.start, s.end ?? endOf(s.start, s.duration_sec)) : '—'
      const after = spanOf(v.start ?? s.start, v.duration_sec ?? s.duration_sec)
      if (before !== after) out.push({ label: '日時', before, after })
    }
    if (v.quality != null && v.quality !== s.quality) out.push({ label: '録画モード', before: s.quality_label ?? qualityLabel(s.quality) ?? '—', after: qualityLabel(v.quality) })
    if (v.repeat != null && v.repeat !== s.repeat) out.push({ label: '毎回録画', before: s.repeat_label ?? repeatLabel(s.repeat) ?? '—', after: repeatLabel(v.repeat) })
    if (v.destination != null && v.destination !== s.destination) out.push({ label: '録画先', before: s.destination ? diskLabel(s.destination, app.status) : '—', after: diskLabel(v.destination, app.status) })
    return out
  }

  async function decide(p, verb) {
    if (verb === 'approve' && !window.confirm(p.kind === 'delete'
      ? `この予約削除の提案を承認しますか？承認すると予約が削除されます。\n\n${summary(p)}`
      : `この提案を承認して実行しますか？\n\n${summary(p)}`)) return
    let reason
    if (verb === 'reject') {
      reason = window.prompt(`この提案を却下します。理由があれば入力してください（空欄可）。\n\n${summary(p)}`)
      if (reason === null) return
    }
    busyId = p.id; message = ''; error = ''
    try {
      await ingressApi(`/proposals/${encodeURIComponent(p.id)}/${verb}`, {
        method: 'POST',
        body: { payload_hash: p.payload_hash, csrf_token: session.csrf_token, ...(reason ? { reason } : {}) },
      })
      message = verb === 'reject' ? '却下しました' : p.kind === 'delete' ? '承認して予約を削除しました' : '承認して実行しました'
      toast(message)
      if (verb === 'approve') loadReservations().catch(() => {})
    } catch (e) {
      error = apiDetailText(e)
    } finally {
      busyId = null
      load().catch(() => {})
    }
  }
</script>

<div class="row" style="justify-content: space-between">
  <h1>承認{#if phase === 'ready'} <span class="muted">{proposals.filter((p) => p.status === 'pending').length} 件待ち</span>{/if}</h1>
  {#if phase === 'ready'}<button class="chip" disabled={busyId !== null} onclick={refresh}>{busyId === 'refresh' ? '…' : '更新'}</button>{/if}
</div>

{#if phase === 'loading'}
  <p class="empty"><span class="spinner"></span>接続中…</p>
{:else if phase === 'forbidden'}
  <div class="card">
    <p>承認はHome AssistantのIngress経由で開いた画面でのみできます。</p>
    <p class="muted">Home Assistantのサイドバーから bdzbridge を開いてください。トークンで開いたこの画面では、提案の確認も承認もできません。</p>
  </div>
{:else if phase === 'error'}
  <div class="card"><p class="error">{error}</p><button class="btn ghost" onclick={boot}>もう一度試す</button></div>
{:else}
  {#if session?.user}<p class="muted">{session.user} として承認できます</p>{/if}
  {#if message}<p class="notice">{message}</p>{/if}
  {#if error}<p class="error" style="white-space: pre-line">{error}</p>{/if}
  {#if proposals.length === 0}<div class="list"><p class="empty">提案はありません</p></div>{/if}
  {#each proposals as p (p.id)}
    <div class="card" class:dim={p.status !== 'pending'} class:delete={p.kind === 'delete'}>
      <div class="row" style="justify-content: space-between; align-items: flex-start">
        <span>
          {#if p.status === 'pending'}<span class="mark" style="background:#ff9500">承認待ち</span>{:else}<span class="mark dim">{STATUS[p.status] ?? p.status}</span>{/if}
          {#if p.kind === 'delete'}<span class="mark">予約削除</span>{/if}
          <span class="title">{proposalKindLabel(p.kind)}：{titleOf(p)}</span>
        </span>
      </div>
      {#if p.kind === 'create'}
        <div class="sub">{spanOf(p.payload.start, p.payload.duration_sec)}</div>
        <div class="sub">{channelOf(p.payload)} · {repeatLabel(p.payload.repeat)} · {qualityLabel(p.payload.quality)} · 録画先 {diskLabel(p.payload.destination, app.status)}</div>
      {:else if p.kind === 'delete'}
        {#if p.target_snapshot}
          <div class="sub">{spanOf(p.target_snapshot.start, p.target_snapshot.duration_sec)}</div>
          <div class="sub">{targetLine(p.target_snapshot)}</div>
        {:else}
          <div class="sub">予約ID {p.payload.reservation_id}</div>
        {/if}
        {#if p.status === 'pending'}<div class="warn danger"><b>承認するとこの予約が削除されます。</b></div>{/if}
      {:else if p.target_snapshot}
        <div class="sub">現在：{p.target_snapshot.service_name ?? ''} {p.target_snapshot.start ? fmtSpan(p.target_snapshot.start, p.target_snapshot.end ?? endOf(p.target_snapshot.start, p.target_snapshot.duration_sec)) : ''} · {p.target_snapshot.repeat_label ?? repeatLabel(p.target_snapshot.repeat)} · {p.target_snapshot.quality_label ?? qualityLabel(p.target_snapshot.quality)}{p.target_snapshot.destination ? ' · 録画先 ' + diskLabel(p.target_snapshot.destination, app.status) : ''}</div>
        {#each diffs(p) as d (d.label)}<div class="diff"><span class="muted">{d.label}</span> {d.before} <span class="muted">→</span> <b>{d.after}</b></div>{/each}
        {#if diffs(p).length === 0}<div class="sub">変更点はありません</div>{/if}
      {:else}
        <div class="sub">予約ID {p.payload.reservation_id}</div>
        {#each diffs(p) as d (d.label)}<div class="diff"><span class="muted">{d.label}</span> {d.before} <span class="muted">→</span> <b>{d.after}</b></div>{/each}
      {/if}
      {#if p.conflict_report?.conflicts?.length}
        <div class="warn">
          <b>重複する予約があります</b>
          {#each p.conflict_report.conflicts as c}
            <div>{c.title}<span class="muted">　{c.service_name ?? ''} {c.start ? fmtSpan(c.start, c.end ?? endOf(c.start, c.duration_sec)) : ''}</span></div>
          {/each}
        </div>
      {:else if p.conflict_report && (p.conflict_report.ok === false || p.conflict_report.ok === null || p.conflict_report.error)}
        <div class="warn"><b>競合を確認できませんでした</b>{#if p.conflict_report.error}<div class="muted">{p.conflict_report.error}</div>{/if}</div>
      {:else if p.conflict_report?.ok}
        <div class="sub">競合なし</div>
      {/if}
      {#each p.warnings ?? [] as w}<div class="warn">{w}</div>{/each}
      <div class="sub">作成 {fmtDateTime(p.created_at)} · 期限 {fmtDateTime(p.expires_at)}{#if p.decided_by} · {STATUS[p.status] ?? p.status}：{p.decided_by}{p.decided_at ? '（' + fmtDateTime(p.decided_at) + '）' : ''}{/if}</div>
      {#if proposalResultText(p)}<div class="sub">{proposalResultText(p)}</div>{/if}
      {#if p.status === 'pending'}
        <div class="actions">
          <button class="btn" class:danger={p.kind === 'delete'} disabled={busyId !== null} onclick={() => decide(p, 'approve')}>{busyId === p.id ? '実行中…' : p.kind === 'delete' ? '承認して削除' : '承認して実行'}</button>
          <button class="btn ghost" disabled={busyId !== null} onclick={() => decide(p, 'reject')}>却下</button>
        </div>
      {/if}
    </div>
  {/each}
{/if}

<style>
  .title { font-weight: 600; }
  .sub { color: var(--muted); font-size: 12.5px; margin-top: 2px; }
  .dim { opacity: .65; }
  .diff { font-size: 13.5px; margin-top: 4px; }
  .warn { background: color-mix(in srgb, #ff9500 14%, var(--card)); border-radius: 8px; padding: 8px 10px; margin-top: 8px; font-size: 13px; }
  .warn.danger { background: color-mix(in srgb, var(--danger) 14%, var(--card)); }
  .card.delete { box-shadow: inset 3px 0 0 var(--danger); }
  .notice { color: var(--accent); font-size: 13px; }
  .actions { display: flex; gap: 10px; }
  .actions .btn { flex: 1; }
</style>
