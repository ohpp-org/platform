import { onboarding } from '../api/onboarding'

// Only a random invalidation marker is shared across tabs. Old clients
// stored credentials persistently. Never hydrate those into a new session.
const SESSION_KEY = 'ohpp_session_id'
const freshMarker = () => crypto.getRandomValues(new Uint32Array(4)).join('-')
export const loginMarker = () => localStorage.getItem(SESSION_KEY)
let signingOut = false
localStorage.removeItem('ohpp_device_token')
localStorage.removeItem('ohpp_refresh_token')
let login: { id: string, access: string, refresh: string } | undefined

// Buffer in seconds — refresh when less than this much time remains
const REFRESH_BUFFER_SECONDS = 60

/** Minimal JWT payload we need */
interface JwtPayload {
  exp: number
  sub?: string
}

/** Decode a JWT payload without verifying signature (client-side only) */
function decodeJwtPayload(token: string): JwtPayload | null {
  try {
    const parts = token.split('.')
    if (parts.length !== 3) return null
    const payload = parts[1]
    const decoded = atob(payload.replace(/-/g, '+').replace(/_/g, '/'))
    return JSON.parse(decoded)
  } catch {
    return null
  }
}

export function signInPath(path = window.location.pathname, hash = window.location.hash) {
  return path === '/register-app' && hash.startsWith('#challenge=') ? '/login' + hash : '/login'
}

/** Compare sessions locally. The provider authenticates the token on submission. */
export function sessionSubject(token = getAccessToken()) {
  const id = token && decodeJwtPayload(token)?.sub
  return typeof id === 'string' && id.trim() ? id : null
}

/** Check if a token is expired or will expire within the buffer period */
function isTokenExpiring(token: string, bufferSeconds = 0): boolean {
  const payload = decodeJwtPayload(token)
  if (!payload?.exp) return true
  const nowSeconds = Math.floor(Date.now() / 1000)
  return payload.exp - nowSeconds <= bufferSeconds
}

export function sessionId(): string | null {
  if (login && localStorage.getItem(SESSION_KEY) !== login.id) login = undefined
  return login?.id ?? null
}

export function getAccessToken(): string | null {
  return sessionId() ? login!.access : null
}

export function getRefreshToken(): string | null {
  return sessionId() ? login!.refresh : null
}

export function setTokens(access: string, refresh: string): void {
  signingOut = false
  const id = freshMarker()
  localStorage.setItem(SESSION_KEY, id)
  login = { id, access, refresh }
}

export function clearTokens(): void {
  if (sessionId()) localStorage.setItem(SESSION_KEY, freshMarker())
  login = undefined
}

export async function signOut() {
  if (signingOut) return
  signingOut = true
  const refreshToken = getRefreshToken()
  clearTokens()
  window.dispatchEvent(new Event('ohpp-signout'))
  if (refreshToken) {
    try {
      const { response } = await onboarding.POST('/api/auth/logout', {
        body: { refreshToken }, signal: AbortSignal.timeout(5000),
      })
      if (response.status !== 204) throw new Error()
    } catch {
      window.location.replace('/login?local-signout')
      return
    }
  }
  window.location.replace('/login')
}

/** Check if the user has a valid (non-expired) session */
export function hasValidSession(): boolean {
  const accessToken = getAccessToken()
  if (!accessToken) return false

  // If access token is still valid, session is good
  if (!isTokenExpiring(accessToken, 0)) return true

  // If access token is expired but refresh token exists and isn't expired, session can be restored
  const refreshToken = getRefreshToken()
  if (refreshToken && !isTokenExpiring(refreshToken, 0)) return true

  return false
}

function credentials() {
  return { id: sessionId(), access: getAccessToken(), refresh: getRefreshToken() }
}

type Credentials = ReturnType<typeof credentials>

function current({ id, access, refresh }: Credentials) {
  return sessionId() === id && getAccessToken() === access && getRefreshToken() === refresh
}

// Only callers using the same credentials can share an in-flight refresh.
let pending: { source: Credentials, result: Promise<boolean> } | undefined

export async function refreshAccessToken(): Promise<boolean> {
  if (pending && current(pending.source)) return pending.result
  const source = credentials()
  const result = doRefresh(source)
  pending = { source, result }
  try {
    return await result
  } finally {
    if (pending?.result === result) pending = undefined
  }
}

async function doRefresh(source: Credentials): Promise<boolean> {
  const refreshToken = source.refresh
  if (!refreshToken) return false

  // If refresh token itself is expired, no point trying
  if (isTokenExpiring(refreshToken, 0)) {
    clearTokens()
    return false
  }

  try {
    const { response, data } = await onboarding.POST('/api/auth/refresh', { body: { refreshToken } })
    if (response.status !== 200 || !data?.accessToken || !data.refreshToken) {
      if (current(source)) clearTokens()
      return false
    }
    const subject = sessionSubject(source.access)
    if (!current(source) || !subject || sessionSubject(data.accessToken) !== subject ||
        data.userId !== subject) return false
    login = { id: source.id!, access: data.accessToken, refresh: data.refreshToken }
    return true
  } catch {
    // Network error — don't clear tokens, might be temporary
    return false
  }
}

/**
 * Ensure we have a fresh access token.
 * Refreshes proactively if the token is about to expire.
 * Returns the valid access token, or null if re-login is required.
 */
export async function ensureFreshToken(): Promise<string | null> {
  const id = sessionId()
  const accessToken = getAccessToken()

  // No token at all
  if (!accessToken) return null

  // Token still has plenty of time
  if (!isTokenExpiring(accessToken, REFRESH_BUFFER_SECONDS)) {
    return accessToken
  }

  // Token is expiring soon — try to refresh
  const refreshed = await refreshAccessToken()
  if (refreshed && sessionId() === id) {
    return getAccessToken()
  }

  return null
}

// A failed refresh may belong to a session that has already been replaced.
export async function refreshOrSignIn(): Promise<void> {
  const source = credentials()
  if (await refreshAccessToken()) return
  if (current(source)) clearTokens()
  if (!signingOut && !getAccessToken()) window.location.replace(signInPath())
}

/**
 * Start a background timer that refreshes the token proactively.
 * Call this after login. Returns a cleanup function to stop the timer.
 */
export function startTokenRefreshTimer(): () => void {
  const CHECK_INTERVAL_MS = 30_000 // Check every 30 seconds

  const intervalId = setInterval(async () => {
    const accessToken = getAccessToken()
    if (!accessToken) {
      clearInterval(intervalId)
      return
    }

    // If token is expiring within the buffer, refresh it
    if (isTokenExpiring(accessToken, REFRESH_BUFFER_SECONDS)) {
      await refreshOrSignIn()
    }
  }, CHECK_INTERVAL_MS)

  return () => clearInterval(intervalId)
}
