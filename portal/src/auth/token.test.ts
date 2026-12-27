import { client } from '../api/client'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import {
  clearTokens,
  ensureFreshToken,
  getAccessToken,
  getRefreshToken,
  hasValidSession,
  refreshAccessToken,
  setTokens,
  startTokenRefreshTimer,
  signInPath,
  signOut,
} from './token'

function jwt(expiresAtSeconds: number): string {
  const payload = btoa(JSON.stringify({ exp: expiresAtSeconds, sub: 'account' }))
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replaceAll('=', '')
  return `header.${payload}.signature`
}

describe('Portal token lifecycle', () => {
  const now = new Date('2026-08-01T08:00:00Z')
  const nowSeconds = Math.floor(now.getTime() / 1000)

  beforeEach(() => {
    localStorage.clear()
    vi.useFakeTimers()
    vi.setSystemTime(now)
    vi.restoreAllMocks()
  })

  it('keeps credentials only in this tab’s memory and invalidates a stale tab', () => {
    setTokens(jwt(nowSeconds + 600), jwt(nowSeconds + 1800))
    for (const storage of [localStorage, sessionStorage]) {
      expect(storage.getItem('ohpp_device_token')).toBeNull()
      expect(storage.getItem('ohpp_refresh_token')).toBeNull()
      for (let i = 0; i < storage.length; i++) expect(storage.getItem(storage.key(i)!)).not.toContain('signature')
    }
    localStorage.setItem('ohpp_session_id', 'other')
    expect(getAccessToken()).toBeNull()
    expect(getRefreshToken()).toBeNull()
    clearTokens()
    expect(localStorage.getItem('ohpp_session_id')).toBe('other')
  })

  it('signs out locally immediately and preserves the warning when provider logout fails', async () => {
    const replace = vi.fn()
    const hidden = vi.fn()
    window.addEventListener('ohpp-signout', hidden)
    const original = window
    vi.stubGlobal('window', { location: { replace }, dispatchEvent: original.dispatchEvent.bind(original) })
    try {
      setTokens(jwt(nowSeconds + 900), jwt(nowSeconds + 1800))
      let finish!: (response: Response) => void
      const request = vi.fn(() => new Promise<Response>(resolve => { finish = resolve }))
      vi.stubGlobal('fetch', request)
      const first = signOut()
      void signOut()
      expect(hidden).toHaveBeenCalledOnce()
      expect(getAccessToken()).toBeNull()
      expect(replace).not.toHaveBeenCalled()
      finish(new Response(null, { status: 503 }))
      await first
      expect(request).toHaveBeenCalledOnce()
      expect(replace).toHaveBeenCalledWith('/login?local-signout')
    } finally {
      original.removeEventListener('ohpp-signout', hidden)
      vi.unstubAllGlobals()
    }
  })

  it('Token_HasValidSession_UsesLiveAccessToken', () => {
    setTokens(jwt(nowSeconds + 600), jwt(nowSeconds + 1800))
    expect(hasValidSession()).toBe(true)
  })

  it('Token_HasValidSession_UsesLiveRefreshTokenWhenAccessExpired', () => {
    setTokens(jwt(nowSeconds - 1), jwt(nowSeconds + 1800))
    expect(hasValidSession()).toBe(true)
  })

  it('Token_EnsureFreshToken_RefreshesExpiringAccessToken', async () => {
    setTokens(jwt(nowSeconds + 30), jwt(nowSeconds + 1800))
    const refreshedAccess = jwt(nowSeconds + 900)
    const refreshedRefresh = jwt(nowSeconds + 3600)
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue(new Response(JSON.stringify({
      userId: 'account', accessToken: refreshedAccess,
      refreshToken: refreshedRefresh,
    }), { status: 200 })))

    expect(await ensureFreshToken()).toBe(refreshedAccess)
    expect(getRefreshToken()).toBe(refreshedRefresh)
  })

  it('Token_RefreshAccessToken_DeduplicatesConcurrentRequests', async () => {
    setTokens(jwt(nowSeconds + 30), jwt(nowSeconds + 1800))
    const fetchMock = vi.fn().mockResolvedValue(new Response(JSON.stringify({
      userId: 'account', accessToken: jwt(nowSeconds + 900),
      refreshToken: jwt(nowSeconds + 3600),
    }), { status: 200 }))
    vi.stubGlobal('fetch', fetchMock)

    await Promise.all([refreshAccessToken(), refreshAccessToken(), refreshAccessToken()])

    expect(fetchMock).toHaveBeenCalledTimes(1)
  })

  it('discards a refresh body delivered after sign-out', async () => {
    setTokens(jwt(nowSeconds + 30), jwt(nowSeconds + 1800))
    let finish!: (body: unknown) => void
    const json = vi.fn(() => new Promise(resolve => { finish = resolve }))
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue({ ok: true, status: 200, headers:new Headers({'content-type':'application/json', 'content-length':'56'}), json }))

    const pending = ensureFreshToken()
    await vi.waitFor(() => expect(json).toHaveBeenCalled())
    expect(json).toHaveBeenCalled()
    clearTokens()
    finish({ userId: 'account', accessToken: jwt(nowSeconds + 900), refreshToken: jwt(nowSeconds + 3600) })

    expect(await pending).toBeNull()
    expect(getAccessToken()).toBeNull()
    expect(getRefreshToken()).toBeNull()
  })

  it.each([200, 401])('ignores a delayed %i from the prior login', async status => {
    setTokens(jwt(nowSeconds + 30), jwt(nowSeconds + 1800))
    const fetchMock = vi.fn().mockResolvedValue(Response.json({
      userId: 'account', accessToken: jwt(nowSeconds + 900), refreshToken: jwt(nowSeconds + 3600),
    }, { status }))
    vi.stubGlobal('fetch', fetchMock)
    const pending = refreshAccessToken()
    const access = jwt(nowSeconds + 800)
    const refresh = jwt(nowSeconds + 3200)
    setTokens(access, refresh)

    expect(await pending).toBe(false)
    expect(getAccessToken()).toBe(access)
    expect(getRefreshToken()).toBe(refresh)
  })

  it('lets a new login refresh independently of a pending request', async () => {
    setTokens(jwt(nowSeconds + 30), jwt(nowSeconds + 1800))
    const access = jwt(nowSeconds + 900)
    vi.stubGlobal('fetch', vi.fn()
      .mockResolvedValueOnce(new Response(null, { status: 401 }))
      .mockResolvedValueOnce(Response.json({ userId: 'account', accessToken: access, refreshToken: jwt(nowSeconds + 3600) })))
    const previous = refreshAccessToken()
    setTokens(jwt(nowSeconds + 20), jwt(nowSeconds + 1900))
    expect(await ensureFreshToken()).toBe(access)
    expect(await previous).toBe(false)
  })

  it('does not sign out a replacement session when a background refresh fails', async () => {
    setTokens(jwt(nowSeconds + 30), jwt(nowSeconds + 1800))
    const access = jwt(nowSeconds + 800)
    vi.stubGlobal('fetch', vi.fn(async () => {
      setTokens(access, jwt(nowSeconds + 3200))
      throw new Error('offline')
    }))
    const stop = startTokenRefreshTimer()
    await vi.advanceTimersByTimeAsync(30_000)
    stop()
    expect(getAccessToken()).toBe(access)
  })

  it('ignores an earlier request’s 401 even when the next login reused the access token', async () => {
    const access = jwt(nowSeconds + 600)
    const refresh = jwt(nowSeconds + 1800)
    setTokens(access, refresh)
    const refreshRequest = vi.fn().mockResolvedValue(new Response(null, { status: 401 }))
    vi.stubGlobal('fetch', refreshRequest)
    await client.GET('/api/users/me/summary', {
      baseUrl: window.location.origin,
      fetch: async () => {
        setTokens(access, refresh)
        return new Response(null, { status: 401 })
      },
    })
    expect(refreshRequest).not.toHaveBeenCalled()
    expect(getAccessToken()).toBe(access)
  })

  it('still returns to sign-in when proactive refresh expires before a 401', async () => {
    const replace = vi.fn()
    const origin = window.location.origin
    vi.stubGlobal('window', { location: { replace, pathname: '/register-app', hash: '#challenge=abc' } })
    try {
      setTokens(jwt(nowSeconds - 1), jwt(nowSeconds - 1))
      await client.GET('/api/users/me/summary', {
        baseUrl: origin,
        fetch: async () => new Response(null, { status: 401 }),
      })
      expect(replace).toHaveBeenCalledWith('/login#challenge=abc')
    } finally {
      vi.unstubAllGlobals()
    }
  })

  it('Token_RefreshAccessToken_NetworkFailurePreservesTokens', async () => {
    const access = jwt(nowSeconds + 30)
    const refresh = jwt(nowSeconds + 1800)
    setTokens(access, refresh)
    vi.stubGlobal('fetch', vi.fn().mockRejectedValue(new Error('offline')))

    expect(await refreshAccessToken()).toBe(false)
    expect(getAccessToken()).toBe(access)
    expect(getRefreshToken()).toBe(refresh)
  })
})

it('keeps only a connection invitation on forced sign-in', () => {
  expect(signInPath('/register-app', '#challenge=abc')).toBe('/login#challenge=abc')
  expect(signInPath('/settings', '#challenge=abc')).toBe('/login')
  expect(signInPath('/register-app', '#next=https://other.example')).toBe('/login')
})
