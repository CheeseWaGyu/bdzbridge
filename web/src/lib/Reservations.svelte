<script>
  import { loadPref, savePref } from '../prefs.js'
  import { api, ApiError, conditionStillListed, CONDITION_NOT_LISTED, defaultDevice, deviceHeading, deviceListErrorText, diskChoices, diskLabel, emptyListText, fmtDate, fmtDateTime, fmtTime, getToken, ingressApi, MUSE_CREATED_LABEL, offersGuide, repeatOptions, sortTvReservations, tvOverlapLabel, tvReadVia, tvRecordingStatusLabel, tvReservationFacts, whyNotChanging } from '../api.js'
  import { actOnReservation, app, loadReservations, toast } from '../store.svelte.js'
  import DeviceSwitch from './DeviceSwitch.svelte'
  // tokenless: the Ingress screen, where only the KJ list can be read (the BDZ list
  // needs the token); the switcher still shows BDZ, with the reason in its place.
  let { tokenless = false } = $props()
  let device = $state(defaultDevice(!tokenless, loadPref('resDevice', null)))
  function setDevice(d) {
    device = d
    if (!tokenless) savePref('resDevice', d)
    if (d === 'kj' && kjList === null && !kjBusy) loadKj()
  }
  // the KJ television's reservations, view-only here: changes go through proposals
  let kjList = $state(null)
  let kjBusy = $state(false)
  let kjError = $state('')
  async function loadKj() {
    kjBusy = true; kjError = ''
    try {
      const read = tvReadVia(!!getToken()) === 'token' ? api : ingressApi
      kjList = sortTvReservations((await read('/tv/reservations')).items ?? [])
    } catch (e) { kjError = deviceListErrorText('kj', 'reservations', e) } finally { kjBusy = false }
  }
  if (device === 'kj') loadKj()
  let confirmTarget = $state(null)
  let busy = $state(false)
  let error = $state('')
  let rules = $state([])
  let autoLog = $state([])
  let autoOpen = $state(false)
  let autoBusy = $state(false)
  async function loadAuto() {
    try { [rules, autoLog] = await Promise.all([api('/rules'), api('/rules/log', { query: { limit: 10 } })]) } catch { /* older server */ }
  }
  $effect(() => { if (!tokenless) loadAuto() })
  async function toggleRule(r) { await api(`/rules/${r.id}`, { method: 'PATCH', body: { enabled: !r.enabled } }); await loadAuto() }
  async function moveRule(r, to) { await api(`/rules/${r.id}`, { method: 'PATCH', body: { destination: to } }); await loadAuto() }
  async function deleteRule(r) { await api(`/rules/${r.id}`, { method: 'DELETE' }); await loadAuto(); toast('自動予約を削除しました') }
  async function runRules() {
    autoBusy = true; error = ''
    try {
      const res = await api('/rules/run', { method: 'POST' })
      toast(`自動予約: ${res.reserved} 件予約${res.conflicts ? '、重複 ' + res.conflicts + ' 件' : ''}${res.errors ? '、失敗 ' + res.errors + ' 件' : ''}`)
      await Promise.all([loadReservations(), loadAuto()])
    } catch (e) { error = e.message } finally { autoBusy = false }
  }
  const statusLabel = { reserved: '予約', conflict: '重複', error: '失敗' }
  // the recorder's own keyword conditions (おまかせ・まる録): create and delete only, never update, because a
  // condition read over the LAN lacks the channel narrowing the recorder's screen can set
  let recRules = $state([])
  let recOpen = $state(false)
  let recBusy = $state(false)
  let recForm = $state({ keywords: '', excluded: '', logic: 'OR', genre: '', sub: '', broadcasting_scope: 'ALL', time_scope: 'ALL', destination: 'HDD', quality: '' })
  // a genre's sub-genres are its own, so the choice cannot survive a change of genre
  $effect(() => { if (recForm.genre === '') recForm.sub = '' })
  const splitWords = (text) => text.split(/[、,\s]+/).map((w) => w.trim()).filter(Boolean)
  // the genres with sub-genres, less the extension area (0xE): the table holds it so that it is the whole
  // standard, but it is not a kind of programme and a condition cannot look for it
  const ruleGenres = $derived(Object.keys(app.defaults?.sub_genres ?? {}).filter((k) => Number(k) !== 0xE))
  async function loadRecRules() {
    try { recRules = await api('/recorder-rules') } catch { recRules = [] }
  }
  $effect(() => { if (recOpen) loadRecRules() })
  async function addRecRule(e) {
    e.preventDefault()
    const keywords = splitWords(recForm.keywords), excluded = splitWords(recForm.excluded)
    if (!keywords.length && recForm.genre === '') { toast('キーワードかジャンルを指定してください'); return }
    if (keywords.length > 5 || excluded.length > 2) { toast('キーワードは 5 つ、除外は 2 つまでです'); return }
    recBusy = true
    try {
      const body = { keywords, excluded, logic: recForm.logic, broadcasting_scope: recForm.broadcasting_scope, time_scope: recForm.time_scope }
      if (recForm.genre !== '') {
        body.genre_level1 = Number(recForm.genre)
        if (recForm.sub !== '') body.genre_level2 = Number(recForm.sub)
      }
      if (recForm.quality) body.quality = recForm.quality
      body.destination = recForm.destination
      const made = await api('/recorder-rules', { method: 'POST', body })
      toast(`本体に登録しました: ${made.name}`)
      recForm = { ...recForm, keywords: '', excluded: '' }
      await loadRecRules()
    } catch (err) { toast(err.message) } finally { recBusy = false }
  }
  async function deleteRecRule(r) {
    if (!window.confirm(`「${r.name}」を本体から削除します。本体で設定したチャンネルの絞り込みも一緒に消えます。`)) return
    try {
      if (!conditionStillListed(await api('/recorder-rules'), r)) throw new ApiError(404, CONDITION_NOT_LISTED)
      await api(`/recorder-rules/${r.id}`, { method: 'DELETE' })
      toast('本体から削除しました')
    } catch (err) { toast(err.status === 404 ? CONDITION_NOT_LISTED : err.message) }
    await loadRecRules()
  }
  const SORTS = [['time', '日時'], ['genre', 'ジャンル'], ['channel', '局']]
  let sort = $state(loadPref('resSort', null) || 'time')
  $effect(() => { savePref('resSort', sort) })
  const byStart = (a, b) => new Date(a.start) - new Date(b.start)
  // [{ key, label, items }] in display order; a single unlabeled group for the plain time order
  const groups = $derived.by(() => {
    const list = [...app.reservations].sort(byStart)
    if (sort === 'time') return [{ key: 'all', label: '', items: list }]
    const keyOf = sort === 'genre'
      ? (r) => [r.genres[0]?.level1 ?? 99, r.genres[0]?.label ?? 'ジャンル不明']
      : (r) => [r.service_name ?? r.broadcasting, r.service_name ?? r.broadcasting]
    const m = new Map()
    for (const r of list) {
      const [k, label] = keyOf(r)
      if (!m.has(k)) m.set(k, { key: String(k), label, items: [] })
      m.get(k).items.push(r)
    }
    return [...m.entries()].sort(([a], [b]) => (typeof a === 'number' ? a - b : String(a).localeCompare(String(b), 'ja'))).map(([, g]) => g)
  })

  async function refresh() { busy = true; try { await loadReservations() } finally { busy = false } }
  let editing = $state(false)
  let quality = $state('LSR')
  let repeat = $state('none')
  let destination = $state('HDD')
  const disks = $derived(diskChoices(app.status, confirmTarget?.destination))
  const ruleDisks = $derived(diskChoices(app.status))
  function startEdit() { quality = confirmTarget.quality; repeat = confirmTarget.repeat; destination = confirmTarget.destination; editing = true }
  // both find the reservation again first: the id in a list left open may be one the recorder has renumbered
  async function save() {
    busy = true; error = ''
    try {
      await actOnReservation(confirmTarget, (r) => api(`/reservations/${r.id}`, { method: 'PATCH', body: { quality, repeat, destination: destination !== r.destination ? destination : undefined } }))
      toast('予約を変更しました'); editing = false; confirmTarget = null
    } catch (e) { error = e.message } finally { busy = false }
  }
  async function remove() {
    if (!window.confirm('この予約を削除しますか？')) return
    busy = true; error = ''
    try {
      await actOnReservation(confirmTarget, (r) => api(`/reservations/${r.id}`, { method: 'DELETE' }))
      toast('予約を削除しました'); confirmTarget = null
    } catch (e) { error = e.message } finally { busy = false }
  }
</script>

<div class="row" style="justify-content: space-between"><h1>{deviceHeading(device, 'reservations')} {#if device === 'kj'}{#if kjList}<span class="muted">{kjList.length} 件</span>{/if}{:else if !tokenless}<span class="muted">{app.reservations.length} 件</span>{/if}</h1>{#if !(tokenless && device === 'bdz')}<button class="chip" onclick={() => (device === 'kj' ? loadKj() : refresh())}>{busy || kjBusy ? '…' : '更新'}</button>{/if}</div>
<DeviceSwitch {device} onchange={setDevice} />
{#if device === 'kj'}
  {#if kjError}<div class="card"><p class="error">{kjError}</p><button class="btn ghost" onclick={loadKj}>もう一度試す</button></div>
  {:else if kjList === null}<div class="list"><p class="empty"><span class="spinner"></span>KJテレビ（49X8500C）の予約を読み込んでいます</p></div>
  {:else}
    {#if kjList.length === 0}<div class="list"><p class="empty">{emptyListText('kj', 'reservations')}</p></div>{/if}
    <div class="list">
      {#each kjList as r (r.id)}
        <div class="item">
          <span class="time">{fmtDate(r.start)}<br /><span class="muted">{fmtTime(r.start)}</span></span>
          <span>
            {#if tvRecordingStatusLabel(r.recording_status)}<span class="mark">{tvRecordingStatusLabel(r.recording_status)}</span>{/if}{#if tvOverlapLabel(r.overlap_status)}<span class="mark" style="background:#ff9500">{tvOverlapLabel(r.overlap_status)}</span>{/if}{#if r.muse_created}<span class="mark now">{MUSE_CREATED_LABEL}</span>{/if}<span class="title">{r.title || '(タイトルなし)'}</span>
            <div class="sub">{tvReservationFacts(r)}</div>
          </span>
        </div>
      {/each}
    </div>
    <p class="muted">KJテレビ（49X8500C）の予約はここでは見るだけです。変更・削除は承認タブの提案から行います。</p>
  {/if}
{:else if tokenless}
  <div class="card">
    <p>BDZ（EW510）の予約一覧にはトークンが必要です。</p>
    <p class="muted">この画面はHome AssistantのIngress経由で開かれているため、トークンなしで見られるのはKJテレビ（49X8500C）の予約だけです。BDZの予約は、トークンで開いた画面で見られます。</p>
  </div>
{:else}
<div class="card">
  <button class="row" style="width:100%; justify-content: space-between" onclick={() => (autoOpen = !autoOpen)}>
    <span class="title">自動予約 <span class="muted">{rules.length} 件のキーワード</span></span><span class="muted">{autoOpen ? '閉じる' : '開く'}</span>
  </button>
  {#if autoOpen}
    {#if rules.length === 0}<p class="muted">検索タブでキーワードを検索して「自動予約」を押すと登録できます。番組表の更新のたびに該当番組を予約して通知します。</p>{/if}
    {#each rules as r (r.id)}
      <div class="field">
        <span><b>{r.query}</b><br /><span class="muted">{r.service_name ?? (r.broadcasting ? app.defaults?.broadcastings?.[r.broadcasting] ?? r.broadcasting : '全放送')} · {r.quality} · {r.title_only ? 'タイトル' : 'タイトル+説明'}</span></span>
        <span class="row">{#if ruleDisks.length > 1 || r.destination !== 'HDD'}<select value={r.destination} onchange={(e) => moveRule(r, e.target.value)}>{#each diskChoices(app.status, r.destination) as [k, v] (k)}<option value={k}>{v}</option>{/each}</select>{/if}<button class="chip" class:on={r.enabled} onclick={() => toggleRule(r)}>{r.enabled ? '有効' : '停止中'}</button><button class="chip" onclick={() => deleteRule(r)}>削除</button></span>
      </div>
    {/each}
    {#if rules.length}<button class="btn ghost" disabled={autoBusy} onclick={runRules}>{autoBusy ? '実行中…' : '今すぐ実行'}</button>{/if}
    {#if autoLog.length}
      <p class="muted" style="margin:10px 0 4px">最近の結果</p>
      {#each autoLog as l (l.id)}<div class="muted">{fmtDateTime(l.start)} {l.title} — {statusLabel[l.status] ?? l.status}{l.message ? '（' + l.message + '）' : ''}</div>{/each}
    {/if}
  {/if}
</div>
<div class="card">
  <button class="row" style="width:100%; justify-content: space-between" onclick={() => (recOpen = !recOpen)}>
    <span class="title">レコーダーのおまかせ・まる録{#if recOpen} <span class="muted">{recRules.length} 件</span>{/if}</span><span class="muted">{recOpen ? '閉じる' : '開く'}</span>
  </button>
  {#if recOpen}
    <p class="muted">レコーダー本体が自分で番組を探して録画する条件です。このサーバーが止まっていても働きます。対象チャンネルの絞り込みは本体でしか設定できず、ここには表示されません。</p>
    {#each recRules as r (r.id)}
      <div class="field">
        <span><b>{r.name}</b><br /><span class="muted">{r.keywords.join('、')}{r.excluded.length ? '　除外: ' + r.excluded.join('、') : ''} · {r.logic === 'AND' ? 'すべて含む' : 'いずれか含む'} · {r.broadcasting_scope_label} · {r.time_scope_label}{r.genres[0] ? ' · ' + r.genres[0].label + (r.genres[0].label2 ? ' / ' + r.genres[0].label2 : '') : ''}{r.quality ? ' · ' + r.quality : ''}{r.quality_4k ? ' · 4K: ' + r.quality_4k : ''}</span></span>
        <button class="chip" onclick={() => deleteRecRule(r)}>削除</button>
      </div>
    {/each}
    <form onsubmit={addRecRule}>
      <div class="field"><span>キーワード</span><input bind:value={recForm.keywords} placeholder="、区切りで最大 5 つ" /></div>
      <div class="field"><span>除外ワード</span><input bind:value={recForm.excluded} placeholder="最大 2 つ" /></div>
      <div class="field"><span>検索方法</span><select bind:value={recForm.logic}><option value="OR">いずれかのキーワードを含む</option><option value="AND">すべてのキーワードを含む</option></select></div>
      <div class="field"><span>ジャンル</span><select bind:value={recForm.genre} onchange={() => (recForm.sub = '')}><option value="">指定しない</option>{#each ruleGenres as k}<option value={k}>{app.defaults?.genres?.[k] ?? k}</option>{/each}</select></div>
      {#if recForm.genre !== ''}
        <div class="field"><span>サブジャンル</span><select bind:value={recForm.sub}><option value="">すべて</option>{#each Object.entries(app.defaults?.sub_genres?.[recForm.genre] ?? {}) as [k, v]}<option value={k}>{v}</option>{/each}</select></div>
      {/if}
      <div class="field"><span>放送</span><select bind:value={recForm.broadcasting_scope}><option value="ALL">すべての放送</option><option value="TRD">地上放送</option><option value="BSD">BS放送</option><option value="CSD">CS放送</option>{#if offersGuide(app.status, 'bs4k')}<option value="ADVBSD">BS4K放送</option><option value="ADVCSD">CS4K放送</option>{/if}</select></div>
      <div class="field"><span>時間帯</span><select bind:value={recForm.time_scope}><option value="ALL">すべての時間帯</option><option value="MORNING">朝</option><option value="AFTERNOON">昼</option><option value="NIGHT">夜</option><option value="MIDNIGHT">深夜</option></select></div>
      <div class="field"><span>録画モード</span><select bind:value={recForm.quality}><option value="">既定（{app.defaults?.quality ?? 'LSR'}）</option>{#each Object.entries(app.defaults?.qualities ?? {}) as [k, v]}<option value={k}>{v}</option>{/each}</select></div>
      {#if ruleDisks.length > 1}<div class="field"><span>録画先</span><select bind:value={recForm.destination}>{#each ruleDisks as [k, v] (k)}<option value={k}>{v}</option>{/each}</select></div>{/if}
      <button class="btn" type="submit" disabled={recBusy}>{recBusy ? '登録中…' : '本体に登録'}</button>
    </form>
  {/if}
</div>
<div class="seg">{#each SORTS as [id, label]}<button class:on={sort === id} onclick={() => (sort = id)}>{label}</button>{/each}</div>
{#if app.reservations.length === 0}<div class="list"><p class="empty">{emptyListText('bdz', 'reservations')}</p></div>{/if}
{#each groups as g (g.key)}
  {#if g.label}<div class="group-head">{g.label} <span class="muted">{g.items.length} 件</span></div>{/if}
  <div class="list">
    {#each g.items as r (r.id)}
      <button class="item" onclick={() => (confirmTarget = r)}>
        <span class="time">{fmtDateTime(r.start).replace(' ', '\n')}</span>
        <span>
          {#if r.recording}<span class="mark">録画中</span>{/if}{#if r.conflict}<span class="mark" style="background:#ff9500">重複</span>{/if}{#if r.muse_created}<span class="mark now">{MUSE_CREATED_LABEL}</span>{/if}<span class="title">{r.title}</span>
          <div class="sub">{r.service_name ?? r.broadcasting}{r.genres[0] ? ' · ' + r.genres[0].label : ''} · {r.repeat_label} · {r.quality_label}{r.destination === 'USBHDD' ? ' · ' + diskLabel('USBHDD', app.status) : ''} · {Math.round(r.duration_sec / 60)}分{r.tracks_program ? ' · 番組追従' : ' · 時刻指定'}</div>
        </span>
      </button>
    {/each}
  </div>
{/each}
{/if}

{#if confirmTarget}
  <div class="sheet-bg" onclick={() => { confirmTarget = null; editing = false }} role="presentation"></div>
  <div class="sheet">
    <h2>{#if confirmTarget.muse_created}<span class="mark now">{MUSE_CREATED_LABEL}</span>{/if}{confirmTarget.title}</h2>
    <p class="muted">BDZ（EW510）の予約 · {fmtDateTime(confirmTarget.start)} · {confirmTarget.service_name ?? ''} · {confirmTarget.repeat_label} · {confirmTarget.quality_label}</p>
    {#if editing}
      <label class="field"><span>録画モード</span>
        <select bind:value={quality}>{#each Object.entries(app.defaults?.qualities ?? {}) as [k, v]}<option value={k}>{v}</option>{/each}</select></label>
      <label class="field"><span>毎回録画</span>
        <select bind:value={repeat}>{#each repeatOptions(app.defaults?.repeats, confirmTarget.start) as [k, v] (k)}<option value={k}>{v}</option>{/each}</select></label>
      {#if disks.length > 1}<label class="field"><span>録画先</span>
        <select bind:value={destination}>{#each disks as [k, v] (k)}<option value={k}>{v}</option>{/each}</select></label>{/if}
      <button class="btn" disabled={busy} onclick={save}>{busy ? '送信中…' : '変更を保存'}</button>
      <button class="btn ghost" onclick={() => (editing = false)}>変更をやめる</button>
    {:else}
      {#if !whyNotChanging(confirmTarget)}<button class="btn ghost" disabled={busy} onclick={startEdit}>録画モード・毎回録画を変更</button>{/if}
      <button class="btn danger" disabled={busy} onclick={remove}>この予約を削除</button>
      <button class="btn ghost" onclick={() => (confirmTarget = null)}>閉じる</button>
    {/if}
    {#if error}<p class="error">{error}</p>{/if}
  </div>
{/if}
