import { expect, it } from 'vitest'
import { assertRelease } from '../../release'

it('refuses lab, telemetry and sample configuration in a public build', () => {
  expect(() => assertRelease({ VITE_PROVIDER_NAME: 'North' })).not.toThrow()
  expect(() => assertRelease({ VITE_PORTAL_BRAND: 'saysoh', VITE_PROVIDER_NAME: 'Saysoh' })).not.toThrow()
  for (const setting of [
    { VITE_PORTAL_BRAND: 'saysoh', VITE_PROVIDER_NAME: 'North' },
    { VITE_ENABLE_PROTOCOL_LAB: 'true' }, { VITE_OTEL_EXPORTER_OTLP_ENDPOINT: 'https://collector.org' },
    { VITE_RECOVERY_URL: 'http://localhost' }, { VITE_SAMPLE_ACCOUNT: 'person' },
  ]) expect(() => assertRelease(setting)).toThrow()
})
