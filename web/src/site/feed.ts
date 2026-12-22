/** lib/feed.ts for the browser version: changes are announced by the page that made them. */
const channel = new BroadcastChannel('app:draft-studio:feed')
const local = new Set<(id: string) => void>()

export function changed(id: string): void {
  channel.postMessage({ id })
  for (const cb of local) cb(id)
}

export function watchDrafts(onChange: (id: string) => void): void {
  local.add(onChange)
  channel.addEventListener('message', (e: MessageEvent<{ id: string }>) => {
    onChange(e.data.id)
  })
}
