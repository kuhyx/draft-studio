/** The visitor's drafts in IndexedDB (sandbox.js prefixes the database name per app). */
const NAME = 'draft-studio-site'
const STORE = 'kv'
let opened: Promise<IDBDatabase> | null = null

function db(): Promise<IDBDatabase> {
  opened ??= new Promise((resolve, reject) => {
    const req = indexedDB.open(NAME, 1)
    req.onupgradeneeded = () => req.result.createObjectStore(STORE)
    req.onsuccess = () => {
      resolve(req.result)
    }
    req.onerror = () => {
      reject(req.error ?? new Error('indexedDB'))
    }
  })
  return opened
}

async function run<T>(mode: IDBTransactionMode, work: (s: IDBObjectStore) => IDBRequest): Promise<T> {
  const tx = (await db()).transaction(STORE, mode)
  const req = work(tx.objectStore(STORE))
  return new Promise((resolve, reject) => {
    tx.oncomplete = () => {
      resolve(req.result as T)
    }
    tx.onabort = () => {
      reject(tx.error ?? new Error('indexedDB'))
    }
  })
}

export const get = <T>(key: string) => run<T | undefined>('readonly', (s) => s.get(key))
export const put = (key: string, value: unknown) => run<IDBValidKey>('readwrite', (s) => s.put(value, key))
export const remove = (key: string) => run<undefined>('readwrite', (s) => s.delete(key))
export const keys = async (prefix: string) =>
  (await run<IDBValidKey[]>('readonly', (s) => s.getAllKeys())).map(String).filter((k) => k.startsWith(prefix))

/** One read-change-write at a time, across tabs where the browser has Web Locks. */
let queue: Promise<unknown> = Promise.resolve()
export function locked<T>(work: () => Promise<T>): Promise<T> {
  if ('locks' in navigator) return navigator.locks.request(NAME, work) as Promise<T>
  const next = queue.then(work, work)
  queue = next.catch(() => undefined)
  return next
}
