import createClient from 'openapi-fetch'
import type { components, paths } from './schema'
import { ensureFreshToken, getAccessToken, refreshOrSignIn, sessionId } from '../auth/token'

/**
 * Typed API client generated from the Resolver's OpenAPI spec (swagger.json).
 *
 * Request types (paths, params, bodies) are fully typed from the spec.
 * Response types will be fully typed once ProducesResponseType annotations are
 * added to all controller actions. Until then, response shapes are asserted
 * from the known API contract.
 *
 * To regenerate: npm run generate-api from portal/
 */
export const client = createClient<paths>({
  baseUrl: window.location.origin,
  redirect: 'error',
  referrerPolicy: 'no-referrer',
  cache: 'no-store',
  fetch: request => fetch(request),
})

const requestSessions = new WeakMap<Request, string | null>()

// The mounted view owns consent. Storage may already hold another login
// before the browser delivers its storage event.
let checkView: (() => boolean) | undefined

export function bindViewSession(check: () => boolean) {
  checkView = check
  return () => { checkView = undefined }
}

// Inject auth token into every request (with proactive refresh)
client.use({
  async onRequest({ request }) {
    const current = checkView
    if (current && !current()) throw new Error('Session changed')
    requestSessions.set(request, sessionId())
    const token = await ensureFreshToken()
    if (current && !current()) throw new Error('Session changed')
    if (token) {
      request.headers.set('Authorization', `Bearer ${token}`)
    }
    return request
  },
  async onResponse({ request, response }) {
    // A delayed 401 must not refresh or clear a newer login.
    if (response.status !== 401) return response
    const access = getAccessToken()
    if (!access || (requestSessions.get(request) === sessionId() &&
        request.headers.get('Authorization') === `Bearer ${access}`)) {
      await refreshOrSignIn()
    }
    return response
  },
})

// --- Typed response wrappers ---
// These provide the response shapes until the API has full ProducesResponseType annotations.
// They match the actual JSON output of the controller actions.

export interface UserSummary {
  email: string
  pendingCount: number
  activeApps: number
  activeDevices: number
}

export interface DeviceInfo {
  id: string
  name: string
  deviceType: string
  isActive: boolean
  registeredAt: string
  lastSeenAt: string | null
  hasKey: boolean
}

export interface CreateDeviceResponse {
  id: string
  name: string
  deviceToken: string
}

export type HistoryEntry = components['schemas']['HistoryEntry']

export interface RegisteredApp {
  id: string
  appId: string
  appName: string
  appIcon: string | null
  registeredAt: string
  revokedAt: string | null
  isActive: boolean
}

// --- API functions (typed wrappers) ---

export const api = {
  getUserSummary: async () => {
    const { data, error } = await client.GET('/api/users/me/summary')
    if (error) throw new Error(String(error))
    return data as unknown as UserSummary
  },

  createUser: async () => {
    const { data, error } = await client.POST('/api/users/me')
    if (error) throw new Error(String(error))
    return data
  },

  getHistory: async (page = 1, pageSize = 20) => {
    const { data, response } = await client.GET('/api/history', {
      cache: 'no-store',
      params: { query: { page, pageSize } },
    })
    if (!response.ok || !data?.items) throw new Error('History unavailable')
    return { ...data, items: data.items }
  },

  getHistoryDetail: async (id: string) => {
    const { data, response } = await client.GET('/api/history/{id}', {
      cache: 'no-store',
      params: { path: { id } },
    })
    if (!response.ok || !data) throw new Error('Record unavailable')
    return data
  },

  getDevices: async () => {
    const { data, error } = await client.GET('/api/devices')
    if (error) throw new Error(String(error))
    return data as unknown as DeviceInfo[]
  },

  createDevice: async (name: string, deviceType: string) => {
    const { data, error } = await client.POST('/api/devices', {
      body: { name, deviceType },
    })
    if (error) throw new Error(String(error))
    return data as unknown as CreateDeviceResponse
  },

  deleteDevice: async (id: string) => {
    const { error } = await client.DELETE('/api/devices/{id}', {
      params: { path: { id } },
    })
    if (error) throw new Error(String(error))
  },

  getRegisteredApps: async () => {
    const { data, response } = await client.GET('/api/registrations/apps', { cache: 'no-store' })
    if (response.status !== 200 || !Array.isArray(data)) throw new Error('Connections unavailable')
    return data as RegisteredApp[]
  },

  revokeApp: async (id: string) => {
    const { response } = await client.DELETE('/api/registrations/apps/{id}', {
      params: { path: { id } },
    })
    if (response.status !== 204) throw new Error('Disconnection unconfirmed')
  },
}
