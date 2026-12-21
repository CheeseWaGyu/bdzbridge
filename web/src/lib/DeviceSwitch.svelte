<script>
  // Which machine's list is shown: the BDZ recorder or the KJ television. The same
  // switcher heads the 予約 and 録画 screens, so the machine is never in doubt.
  import { DEVICE_OPTIONS } from '../api.js'
  let { device, onchange } = $props()
</script>

<div class="seg" role="group" aria-label="機器の切り替え">
  {#each DEVICE_OPTIONS as [id, label] (id)}
    <button class:on={device === id} aria-pressed={device === id} onclick={() => onchange(id)}>{label}</button>
  {/each}
</div>
