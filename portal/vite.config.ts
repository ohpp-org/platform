import { assertRelease } from './release'
import { defineConfig } from 'vitest/config'
import react from '@vitejs/plugin-react'

let saysoh = false

export default defineConfig({
  plugins: [react(), {
    name: 'portal-brand',
    configResolved(config) {
      if (config.command === 'build' && config.mode !== 'local-lab') assertRelease(config.env)
      saysoh = config.env.VITE_PORTAL_BRAND === 'saysoh'
    },
    transformIndexHtml: {
      order: 'pre',
      handler(html) {
        return saysoh
          ? html.replace('/favicon.svg', '/saysoh.svg').replace('<title>Portal</title>', '<title>Saysoh</title>')
          : html
      },
    },
  }],
  test: {
    environment: 'jsdom',
    environmentOptions: { jsdom: { url: 'http://localhost' } },
    globals: true,
    setupFiles: './src/test/setup.ts',
    coverage: {
      provider: 'v8',
      reporter: ['text-summary', 'lcov', 'json-summary'],
      reportsDirectory: './coverage',
      include: ['src/**/*.{ts,tsx}'],
      // Exclude generated API client, entrypoints, type-only and test files:
      // coverage should measure hand-written product logic, not codegen or
      // bootstrap glue (keeps the floor meaningful per the plan's 5.1 note).
      exclude: [
        'src/**/*.test.{ts,tsx}',
        'src/test/**',
        'src/**/*.d.ts',
        'src/api/schema.d.ts',
        'src/main.tsx',
        'src/telemetry.ts',
      ],
    },
  },
  server: {
    port: 3000,
    proxy: {
      '/api': {
        target: 'http://localhost:5000',
        changeOrigin: true,
      },
    },
  },
})
