import { cloudflareTest, readD1Migrations } from '@cloudflare/vitest-plugin'
import { defineConfig } from 'vitest/config'

import { root } from './test/appleChain.js'

const migrations = await readD1Migrations('./migrations')
export default defineConfig({
  plugins: [cloudflareTest({ wrangler: { configPath: './wrangler.jsonc' }, miniflare: { bindings: { MIGRATIONS: migrations, APPLE_ROOT_CA: root } } })],
})
