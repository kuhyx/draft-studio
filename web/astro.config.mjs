import { fileURLToPath } from 'node:url'
import { defineConfig } from 'astro/config'

// Static pages served by draft_studio.server on 127.0.0.1. `/` lists drafts,
// `/d/?id=<id>` is the editor. In dev, `/api` and `/locales` go to the
// Python server (DRAFT_STUDIO_PORT, default 8794).
const port = process.env.DRAFT_STUDIO_PORT ?? '8794'
const target = `http://127.0.0.1:${port}`

// SITE_APP=1 (scripts/build_site_app.sh): the browser version. The server's modules are swapped for the
// ones in src/site, which keep everything in the browser.
const site = process.env.SITE_APP === '1'
const alias = ['api', 'feed', 'worker'].map((name) => ({
  find: new RegExp(`^\\./${name}$`),
  replacement: fileURLToPath(new URL(`./src/site/${name}.ts`, import.meta.url)),
}))

export default defineConfig({
  ...(site ? { base: process.env.SITE_BASE ?? '/apps/draft-studio/' } : {}),
  output: 'static',
  build: { format: 'directory' },
  server: { host: '127.0.0.1' },
  vite: {
    ...(site ? { resolve: { alias } } : {}),
    server: {
      proxy: {
        '/api': { target, changeOrigin: true },
        '/locales': { target, changeOrigin: true },
        '/version': { target, changeOrigin: true },
      },
    },
  },
})
