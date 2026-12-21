<script>
  import { api, canRecordOnKj, DEVICE_NAMES, diskChoices, diskLabel, KJ_PROPOSAL_NOTE, repeatOptions, fmtDateTime, fmtTime, findReservation, tvCreateProposalBody, whyNotChanging } from '../api.js'
  import { loadPref, savePref } from '../prefs.js'
  import { actOnReservation, app, loadReservations, toast } from '../store.svelte.js'
  let { program, onclose } = $props()
  let existing = $derived(findReservation(app.resIdx, program))
  let quality = $state(app.defaults?.quality ?? 'LSR')
  let repeat = $state(app.defaults?.repeat ?? 'none')
  let destination = $state('HDD')
  // which machine records: the BDZ directly, or the KJ television by proposal
  let device = $state(loadPref('recordDevice', 'bdz') === 'kj' && canRecordOnKj(program) ? 'kj' : 'bdz')
  function chooseDevice(d) { device = d; savePref('recordDevice', d); conflicts = []; error = '' }
  const disks = $derived(diskChoices(app.status, existing?.destination))
  let busy = $state(false)
  let error = $state('')
  let conflicts = $state([])
  let showExt = $state(false)

  async function reserve(force = false) {
    busy = true; error = ''; conflicts = []
    try {
      await api('/reservations', { method: 'POST', body: { broadcasting: program.broadcasting, service_id: program.service_id, event_id: program.event_id, quality, repeat, force, destination } })
      await loadReservations()
      toast('予約しました')
      onclose()
    } catch (e) {
      if (e.status === 409 && e.body?.detail?.conflicts) { conflicts = e.body.detail.conflicts; error = '同じ時間帯の予約と重なります' }
      else error = e.message
    } finally { busy = false }
  }
  async function reserveKj() {
    busy = true; error = ''; conflicts = []
    try {
      const proposal = await api('/proposals', { method: 'POST', body: tvCreateProposalBody(program, repeat) })
      const clash = proposal?.conflict_report?.conflicts?.length
      toast(clash ? 'KJテレビへの予約提案を作成しました（重なる予約があります。承認タブで確認してください）'
                  : 'KJテレビへの予約提案を作成しました。承認タブで承認すると入ります')
      onclose()
    } catch (e) { error = e.message } finally { busy = false }
  }
  // both find the reservation again first: the id in a list read a while ago may be one the recorder has renumbered
  async function remove() {
    if (!window.confirm('この予約を削除しますか？')) return
    busy = true; error = ''
    try {
      await actOnReservation(existing, (r) => api(`/reservations/${r.id}`, { method: 'DELETE' }))
      toast('予約を削除しました'); onclose()
    } catch (e) { error = e.message } finally { busy = false }
  }
  let editing = $state(false)
  function startEdit() { quality = existing.quality; repeat = existing.repeat; destination = existing.destination; editing = true }
  async function saveEdit() {
    busy = true; error = ''
    try {
      await actOnReservation(existing, (r) => api(`/reservations/${r.id}`, { method: 'PATCH', body: { quality, repeat, destination: destination !== r.destination ? destination : undefined } }))
      toast('予約を変更しました'); editing = false
    } catch (e) { error = e.message } finally { busy = false }
  }
</script>

<div class="sheet-bg" onclick={onclose} role="presentation"></div>
<div class="sheet">
  <p class="muted">{program.service_name} · {fmtDateTime(program.start)}–{fmtTime(program.end)} · {Math.round(program.duration_sec / 60)}分{program.genres[0] ? ' · ' + program.genres[0].label : ''}</p>
  <h2>{program.title}</h2>
  {#if program.description}<p>{program.description}</p>{/if}
  {#if program.extended}
    {#if showExt}<p class="muted" style="white-space: pre-wrap">{program.extended}</p>{:else}<button class="chip" onclick={() => (showExt = true)}>番組内容を表示</button>{/if}
  {/if}

  {#if existing}
    <div class="card" style="margin-top:14px">
      <div><span class="mark">{existing.recording ? '録画中' : '予約済み'}</span>{existing.repeat_label} · {existing.quality_label}{existing.tracks_program ? ' · 番組追従' : ' · 時刻指定'}{existing.destination === 'USBHDD' ? ' · ' + diskLabel('USBHDD', app.status) : ''}</div>
    </div>
    {#if editing}
      <label class="field"><span>録画モード</span>
        <select bind:value={quality}>{#each Object.entries(app.defaults?.qualities ?? {}) as [k, v]}<option value={k}>{v}</option>{/each}</select></label>
      <label class="field"><span>毎回録画</span>
        <select bind:value={repeat}>{#each repeatOptions(app.defaults?.repeats, program.start) as [k, v] (k)}<option value={k}>{v}</option>{/each}</select></label>
      {#if disks.length > 1}<label class="field"><span>録画先</span>
        <select bind:value={destination}>{#each disks as [k, v] (k)}<option value={k}>{v}</option>{/each}</select></label>{/if}
      <button class="btn" disabled={busy} onclick={saveEdit}>{busy ? '送信中…' : '変更を保存'}</button>
      <button class="btn ghost" onclick={() => (editing = false)}>変更をやめる</button>
    {:else}
      {#if !whyNotChanging(existing)}<button class="btn ghost" disabled={busy} onclick={startEdit}>録画モード・毎回録画を変更</button>{/if}
      <button class="btn danger" disabled={busy} onclick={remove}>予約を削除</button>
      {#if canRecordOnKj(program)}
        <p class="muted">{KJ_PROPOSAL_NOTE}</p>
        <button class="btn ghost" disabled={busy} onclick={reserveKj}>{busy ? '送信中…' : 'KJテレビ（49X8500C）にも予約を提案'}</button>
      {/if}
    {/if}
  {:else}
    <div style="margin-top:12px">
      <label class="field"><span>録画先</span>
        <select value={device} onchange={(e) => chooseDevice(e.target.value)}>
          <option value="bdz">{DEVICE_NAMES.bdz}</option>
          <option value="kj" disabled={!canRecordOnKj(program)}>{DEVICE_NAMES.kj}{canRecordOnKj(program) ? '' : '（地上波のみ）'}</option>
        </select></label>
      {#if device === 'bdz'}
        <label class="field"><span>録画モード</span>
          <select bind:value={quality}>{#each Object.entries(app.defaults?.qualities ?? {}) as [k, v]}<option value={k}>{v}</option>{/each}</select></label>
      {:else}
        <p class="muted">録画モードはDR固定です。{KJ_PROPOSAL_NOTE}</p>
      {/if}
      <label class="field"><span>毎回録画</span>
        <select bind:value={repeat}>{#each repeatOptions(app.defaults?.repeats, program.start) as [k, v] (k)}<option value={k}>{v}</option>{/each}</select></label>
      {#if device === 'bdz' && disks.length > 1}<label class="field"><span>録画ディスク</span>
        <select bind:value={destination}>{#each disks as [k, v] (k)}<option value={k}>{v}</option>{/each}</select></label>{/if}
    </div>
    {#if device === 'kj'}
      <button class="btn" disabled={busy} onclick={reserveKj}>{busy ? '送信中…' : 'KJテレビへの予約を提案する'}</button>
    {:else if conflicts.length}
      <div class="card"><div class="muted">重なる予約</div>{#each conflicts as c}<div>{fmtDateTime(c.start)} {c.title}</div>{/each}</div>
      <button class="btn danger" disabled={busy} onclick={() => reserve(true)}>重複を承知で予約する</button>
    {:else}
      <button class="btn" disabled={busy} onclick={() => reserve(false)}>{busy ? '送信中…' : '録画予約する'}</button>
    {/if}
  {/if}
  {#if error}<p class="error">{error}</p>{/if}
  <button class="btn ghost" onclick={onclose}>閉じる</button>
</div>
