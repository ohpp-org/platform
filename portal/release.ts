// Vite substitutes these values into browser JavaScript. Only operator
// presentation settings belong in a public build.
export function assertRelease(env: Record<string, unknown>) {
  if (env.VITE_PORTAL_BRAND === 'saysoh' && env.VITE_PROVIDER_NAME && env.VITE_PROVIDER_NAME !== 'Saysoh') {
    throw new Error('The Saysoh edition uses Saysoh as its provider')
  }
  for (const [name, value] of Object.entries(env)) {
    if (!name.startsWith('VITE_') || !value) continue
    if (['VITE_PROVIDER_NAME', 'VITE_PORTAL_BRAND', 'VITE_OTEL_SERVICE_NAME'].includes(name)) continue
    if (name === 'VITE_ENABLE_PROTOCOL_LAB' && value === 'false') continue
    if (name === 'VITE_RECOVERY_URL' && typeof value === 'string') {
      let url: URL | undefined
      try { url = new URL(value) } catch { /* Never echo invalid configuration. */ }
      if (url?.protocol === 'https:' && !url.username && !url.password &&
          /\.[a-z]+$/i.test(url.hostname) && !/\.(test|invalid|localhost|example|local|internal)$/i.test(url.hostname)) continue
    }
    throw new Error('Unsupported public Portal configuration')
  }
}
