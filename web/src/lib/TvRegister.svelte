<script>
  import { onMount } from 'svelte'
  import { apiDetailText, fmtDateTime, ingressApi, isValidTvPin, tvStatusText } from '../api.js'
  import { toast } from '../store.svelte.js'

  // Registering with the television is the owner's action, like approving a proposal: these
  // calls carry no Authorization header and answer only through the HA Ingress session.
  // GET /tv/status doubles as the CSRF bootstrap for the registration POSTs.
  let phase = $state('loading') // loading | forbidden | ready | error
  let status = $state(null)
  let host = $state('')
  let acceptPlaintextHttpRisk = $state(false)
  let pin = $state('')
  let pinNeeded = $state(false)
  let busy = $state(null) // refresh | start | confirm | capabilities
  let message = $state('')
  let error = $state('')
  let capabilities = $state('')
  let copied = $state(false)
  let reportEl = $state(null)

  const POWER = { active: '電源オン', standby: 'スタンバイ' }

  async function loadStatus() {
    status = await ingressApi('/tv/status')
    if (!host) host = status.host ?? ''
    pinNeeded = status.pending_pin
  }
  async function boot() {
    phase = 'loading'; error = ''
    try {
      await loadStatus()
      phase = 'ready'
    } catch (e) {
      if (e.status === 403) { phase = 'forbidden'; return }
      error = apiDetailText(e)
      phase = 'error'
    }
  }
  onMount(boot)

  // A 403 here means this screen is not coming through Ingress (a stale CSRF token is the
  // one exception: reload the status for a fresh one and let the owner retry).
  async function fail(e) {
    if (e.status === 403 && !apiDetailText(e).includes('CSRF')) { phase = 'forbidden'; return }
    error = apiDetailText(e)
    if (e.status === 403) loadStatus().catch(() => {})
  }

  async function refresh() {
    busy = 'refresh'; error = ''
    try { await loadStatus() } catch (e) { await fail(e) } finally { busy = null }
  }

  async function start(event) {
    event.preventDefault()
    const target = host.trim()
    if (!target) { error = 'テレビのホスト名かIPアドレスを入力してください。'; return }
    busy = 'start'; message = ''; error = ''
    try {
      const res = await ingressApi('/tv/register/start', {
        method: 'POST',
        body: {
          host: target,
          accept_plaintext_http_risk: acceptPlaintextHttpRisk,
          csrf_token: status.csrf_token,
        },
      })
      if (res.status === 'pin_needed') {
        pinNeeded = true
        message = 'テレビの画面にPINが表示されました。4桁の数字を入力してください。'
      } else {
        pinNeeded = false
        message = 'テレビに登録しました'
        toast(message)
      }
      loadStatus().catch(() => {})
    } catch (e) {
      await fail(e)
    } finally { busy = null }
  }

  async function confirm(event) {
    event.preventDefault()
    if (!isValidTvPin(pin)) { error = 'PINはテレビの画面に表示された4桁の数字です。'; return }
    busy = 'confirm'; message = ''; error = ''
    try {
      await ingressApi('/tv/register/confirm', {
        method: 'POST',
        body: { pin, csrf_token: status.csrf_token },
      })
      pin = ''
      pinNeeded = false
      message = 'テレビに登録しました'
      toast(message)
      loadStatus().catch(() => {})
    } catch (e) {
      await fail(e)
    } finally { busy = null }
  }

  // The capability report contains no programme, station, or network address details.
  async function loadCapabilities() {
    busy = 'capabilities'; error = ''; copied = false
    try {
      capabilities = JSON.stringify(await ingressApi('/tv/capabilities'), null, 2)
    } catch (e) {
      await fail(e)
    } finally { busy = null }
  }
  async function copyCapabilities() {
    try {
      await navigator.clipboard.writeText(capabilities)
      copied = true
    } catch {
      reportEl?.select()
      copied = document.execCommand?.('copy') ?? false
      if (!copied) error = 'コピーできませんでした。下の欄を選択してコピーしてください。'
    }
  }
</script>

<div class="row" style="justify-content: space-between">
  <h1>テレビ</h1>
  {#if phase === 'ready'}<button class="chip" disabled={busy !== null} onclick={refresh}>{busy === 'refresh' ? '…' : '更新'}</button>{/if}
</div>

{#if phase === 'loading'}
  <p class="empty"><span class="spinner"></span>接続中…</p>
{:else if phase === 'forbidden'}
  <div class="card">
    <p>テレビの登録はHome AssistantのIngress経由で開いた画面でのみできます。</p>
    <p class="muted">Home Assistantのサイドバーから bdzbridge を開いてください。トークンで開いたこの画面では、テレビの状態確認も登録もできません。</p>
  </div>
{:else if phase === 'error'}
  <div class="card"><p class="error">{error}</p><button class="btn ghost" onclick={boot}>もう一度試す</button></div>
{:else}
  {#if status?.user}<p class="muted">{status.user} として登録できます</p>{/if}
  {#if message}<p class="notice">{message}</p>{/if}
  {#if error}<p class="error" style="white-space: pre-line">{error}</p>{/if}
  <div class="card">
    <div class="title">{tvStatusText(status)}</div>
    {#if status.host}<div class="muted">{status.model ? status.model + ' · ' : ''}{status.host}{status.power ? ' · ' + (POWER[status.power] ?? status.power) : ''}{status.reachable === false ? ' · 応答がありません' : ''}</div>{/if}
    {#if status.cookie_expires_at}<div class="muted">登録の有効期限 {fmtDateTime(status.cookie_expires_at)}{status.renewal_due ? '（更新時期です）' : ''}</div>{/if}
    {#if status.needs_reregistration}<div class="warn">テレビ側で登録が解除されたようです。もう一度登録してください。</div>{/if}
  </div>
  <div class="card">
    <div class="title">{status.registered && !status.needs_reregistration ? '登録し直す' : 'テレビに登録する'}</div>
    <p class="muted">テレビの電源を入れて放送を映した状態で、ホスト名かIPアドレスを送ると、テレビの画面に4桁のPINが表示されます。</p>
    <p class="warn">テレビとの通信は暗号化されないHTTPです。同じネットワーク上で通信を監視できる人に、PINや登録情報を盗み見られるおそれがあります。信頼できる家庭内ネットワークでのみ登録し、可能であればテレビとHome Assistantを他の端末から分離してください。</p>
    <label class="muted"><input type="checkbox" bind:checked={acceptPlaintextHttpRisk} /> 暗号化されない通信のリスクを理解し、このネットワークで登録します</label>
    <form onsubmit={start}>
      <label class="muted" for="tv-host">テレビのホスト名 / IPアドレス</label>
      <input id="tv-host" class="text" type="text" bind:value={host} placeholder="192.168.1.10" autocomplete="off" autocapitalize="off" spellcheck="false" />
      <button class="btn" disabled={busy !== null || !acceptPlaintextHttpRisk}>{busy === 'start' ? '送信中…' : 'PINを表示する'}</button>
    </form>
    {#if pinNeeded}
      <form onsubmit={confirm}>
        <label class="muted" for="tv-pin">テレビの画面のPIN（4桁）</label>
        <input id="tv-pin" class="text pin" type="text" inputmode="numeric" autocomplete="one-time-code" maxlength="4"
          value={pin} oninput={(e) => (pin = e.currentTarget.value.replace(/\D/g, '').slice(0, 4))} placeholder="0000" />
        <button class="btn" disabled={busy !== null || !isValidTvPin(pin)}>{busy === 'confirm' ? '登録中…' : 'PINで登録する'}</button>
      </form>
    {/if}
  </div>
  <div class="card">
    <div class="title">機能レポート</div>
    <p class="muted">テレビが持つ機能と、読み取りの試行結果です。番組名・局名・テレビのアドレスは含まれないので、そのまま貼り付けて共有できます。</p>
    <button class="btn ghost" disabled={busy !== null} onclick={loadCapabilities}>{busy === 'capabilities' ? '取得中…' : '機能レポートを取得'}</button>
    {#if capabilities}
      <textarea class="report" readonly rows="14" bind:this={reportEl} value={capabilities}></textarea>
      <button class="btn ghost" onclick={copyCapabilities}>{copied ? 'コピーしました' : 'レポートをコピー'}</button>
    {/if}
  </div>
{/if}

<style>
  .title { font-weight: 600; }
  .notice { color: var(--accent); font-size: 13px; }
  .warn { background: color-mix(in srgb, #ff9500 14%, var(--card)); border-radius: 8px; padding: 8px 10px; margin-top: 8px; font-size: 13px; }
  form { margin-top: 10px; }
  input.text { display: block; width: 100%; margin-top: 4px; padding: 10px 12px; border: 0; border-radius: 10px; background: var(--chip); }
  input.pin { font-size: 20px; letter-spacing: .35em; text-align: center; font-variant-numeric: tabular-nums; }
  textarea.report { display: block; width: 100%; margin-top: 10px; padding: 10px; border: 0; border-radius: 10px; background: var(--chip); color: inherit; font: 11.5px/1.5 ui-monospace, monospace; resize: vertical; }
</style>
