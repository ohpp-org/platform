import { branded } from '../provider'
import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react'
import { Link, useLocation, useNavigate } from '@tanstack/react-router'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { ensureFreshToken, getAccessToken, sessionId, sessionSubject } from '../auth/token'
import type { UserSummary } from '../api/client'
import { onboarding } from '../api/onboarding'
import { expired, invitationHash, readInvitation } from '../invitation'
import { InvitationStage, Provider } from '../components/Brand'
import { ErrorState } from '../components/ErrorState'

type Outcome = { domain: string, status: 'connected' | 'uncertain' }

export function RegisterApp() {
  const hash = useLocation({ select: location => invitationHash(location.hash) })
  const navigate = useNavigate()
  const [uri, setUri] = useState('')
  const [error, setError] = useState('')
  const [completed, setCompleted] = useState<Outcome>()
  const result = hash ? undefined : completed
  useEffect(() => {
    if (hash) setCompleted(undefined)
  }, [hash])
  const preview = hash ? readInvitation(hash) : undefined

  function review() {
    const result = readInvitation(uri)
    if (!result.invitation) {
      setError(result.error)
      return
    }
    setUri('')
    setError('')
    void navigate({ to: '/register-app', hash: 'challenge=' + encodeURIComponent(result.invitation.payload), replace: true })
  }

  function finish(outcome?: Outcome) {
    setCompleted(outcome)
    void navigate({ to: '/register-app', hash: '', replace: true })
  }

  return (
    <InvitationStage>
      {(!preview || !branded) && <p className="eyebrow">{preview ? 'Connection invitation' : 'Connected services'}</p>}
      <h1 className="page-title" data-testid="ohpp.registerapp.heading">
        {preview?.invitation ? <>Review <em>your invitation.</em></>
          : result?.status === 'uncertain' ? branded ? 'Check the connection' : 'Did it connect?'
          : result ? 'Service connected' : <>Connect <em>a service.</em></>}
      </h1>
      {preview?.invitation ? (
        <Review key={hash} {...preview.invitation} finish={finish} />
      ) : result?.status === 'uncertain' ? (
        <section className="space-y-5">
          <p role="alert" className="problem" data-testid="ohpp.registerapp.error">
            We couldn’t confirm the connection to <strong><bdi>{result.domain}</bdi></strong>. Check Connected services before trying again. If the link expired or was already used, request a new one.
          </p>
          <Link className="primary" to="/apps" replace state={{ checkConnection: true }} data-testid="ohpp.registerapp.check">Check connections</Link>
        </section>
      ) : result ? (
        <section className="panel space-y-5">
          <p role="status" data-testid="ohpp.registerapp.success"><strong><bdi>{result.domain}</bdi></strong> is connected. Return to the service to continue.{!branded && ' Its questions will appear here when they arrive.'}</p>
          <div className="actions">
            <Link className="primary" to="/pending" data-testid="ohpp.registerapp.questions">View questions</Link>
            <Link className="secondary" to="/apps" data-testid="ohpp.registerapp.manage">Manage connections</Link>
          </div>
        </section>
      ) : (
        <section className="space-y-5">
          <p className="muted" id="link-help">
            {branded
              ? 'Copy the invitation link from the service you want to connect. It may call this OHPP. Keep the link private.'
              : 'Start at the service you want to connect. Choose OHPP and copy its invitation. Keep the link private.'}
          </p>
          <label className="field">Connection link
            <textarea rows={4} data-testid="ohpp.registerapp.uri" value={uri} placeholder={branded ? 'Paste the invitation link' : 'ohpp://register?challenge=…'}
              autoComplete="off" spellCheck={false} aria-describedby="link-help" aria-invalid={!!error}
              onChange={event => { setUri(event.target.value); setError(''); if (hash) finish() }} />
          </label>
          {(error || preview?.error) && <p role="alert" className="problem" data-testid="ohpp.registerapp.error">{error || preview?.error}</p>}
          <button className="primary w-full" data-testid="ohpp.registerapp.connect" disabled={!uri.trim()} onClick={review}>Review connection</button>
          <p className="muted text-sm">
            {branded
              ? 'You can check the address before Saysoh contacts the service.'
              : 'You’ll see the claimed domain before your provider contacts the service.'}
          </p>
        </section>
      )}
    </InvitationStage>
  )
}

function Review({ domain, payload, expiry, finish }: {
  domain: string
  payload: string
  expiry: number
  finish: (outcome?: Outcome) => void
}) {
  const [session] = useState(() => ({ id: sessionId(), subject: sessionSubject() }))
  const [sending, setSending] = useState(false)
  const [error, setError] = useState('')
  const cache = useQueryClient()
  const active = useRef(false)
  const started = useRef(false)
  // A different hash remounts this review. A delayed reply must never
  // dismiss a newer invitation or confirm a different connection.
  useLayoutEffect(() => {
    active.current = true
    return () => { active.current = false }
  }, [])
  const sessionChanged = 'Your account or session changed. Sign in again to review this invitation.'

  const isCurrent = useCallback(() =>
    !!session.id && !!session.subject && session.id === sessionId() && session.subject === sessionSubject(),
  [session])

  useEffect(() => {
    function checkSession() {
      if (!isCurrent()) setError(sessionChanged)
    }
    window.addEventListener('storage', checkSession)
    return () => window.removeEventListener('storage', checkSession)
  }, [isCurrent])

  const account = useQuery({
    queryKey: ['user-summary', session],
    queryFn: async () => {
      if (!isCurrent()) return null
      const token = await ensureFreshToken()
      if (!token || !isCurrent() || getAccessToken() !== token) return null
      const { response, data } = await onboarding.GET('/api/users/me/summary', {
        headers: { Authorization: 'Bearer ' + token },
      })
      if (!isCurrent() || response.status === 401) return null
      const summary = data as unknown as UserSummary
      if (!response.ok || !summary?.email?.trim()) throw new Error('Account unavailable')
      return summary
    },
  })

  async function consent() {
    if (started.current) return
    started.current = true
    setSending(true)
    try {
      const token = isCurrent() && await ensureFreshToken()
      if (!active.current) return
      if (!token || !isCurrent() || getAccessToken() !== token) {
        setError(sessionChanged)
        return
      }
      if (expiry <= Date.now()) {
        setError(expired)
        return
      }
      const { response, data } = await onboarding.POST('/api/registrations/process-challenge', {
        body: { challengePayload: payload },
        headers: { Authorization: 'Bearer ' + token },
      })
      if (!active.current) return
      if (!isCurrent() || response.status === 401) {
        setError(sessionChanged)
      } else if (response.status === 200 && (data as { appId?: string } | undefined)?.appId === domain) {
        finish({ domain, status: 'connected' })
      } else {
        finish({ domain, status: 'uncertain' })
      }
    } catch {
      if (active.current && isCurrent()) finish({ domain, status: 'uncertain' })
    } finally {
      if (active.current) setSending(false)
    }
    void cache.invalidateQueries({ queryKey: ['registered-apps'] })
    void cache.invalidateQueries({ queryKey: ['user-summary'], exact: true })
  }

  if (!isCurrent() || account.data === null || error === sessionChanged) {
    return (
      <section className="panel space-y-5">
        <p role="alert" className="problem" data-testid="ohpp.registerapp.error">{sessionChanged}</p>
        <div className="actions">
          <Link className="primary" to="/login" replace hash={'challenge=' + encodeURIComponent(payload)}
            data-testid="ohpp.registerapp.sign-in">Sign in again</Link>
          <button className="secondary" data-testid="ohpp.registerapp.cancel" onClick={() => finish()}>Close</button>
        </div>
      </section>
    )
  }
  if (account.isError) return <ErrorState message="We couldn’t check your account." onRetry={() => account.refetch()} />
  if (!account.data) return <p role="status">Checking account…</p>

  return (
    <section className="space-y-4" data-testid="ohpp.registerapp.preview">
      <div>
        <p className="muted text-sm">{branded ? 'Unverified service address' : 'Claimed domain · not verified'}</p>
        <h2 className="text-2xl font-bold"><bdi>{domain}</bdi></h2>
      </div>
      <p className="notice">
        {branded
          ? 'This address comes from the invitation. Only connect if you requested it and recognise the address.'
          : 'Only connect if you started this invitation and recognise the domain. Anyone can put a domain in a link.'}
      </p>
      <dl className="facts">
        <div><dt>{branded ? 'Saysoh account' : 'Account'}</dt><dd className="break-words"><bdi>{account.data.email}</bdi></dd></div>
        {!branded && <div><dt>Provider</dt><dd><Provider /></dd></div>}
        <div><dt>Link expires</dt><dd>{new Date(expiry).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' })} (local time)</dd></div>
      </dl>
      {branded ? (
        <>
          <p>Saysoh checks the service before connecting. The service can ask questions and see your answers and how you replied.</p>
          <details>
            <summary className="w-fit cursor-pointer py-2 font-semibold">Connection details</summary>
            <p>Saysoh shares your account ID, its service address, a registration ID and an access token. It also returns the invitation ID and the time of connection. The service address may differ from this site.</p>
          </details>
        </>
      ) : (
        <p>Your provider checks the service, then shares your account ID, the provider’s service address and an access token. The address may differ from this site. The service can ask questions and receive your answers and how they were given.</p>
      )}
      <p className="muted">Your sign-in email stays private. Connecting sends no answer. Disconnect later in Connected services.</p>
      {error && <p role="alert" className="problem" data-testid="ohpp.registerapp.error">{error}</p>}
      <div className="grid gap-2">
        {!error && <button className="primary" data-testid="ohpp.registerapp.confirm" onClick={consent} disabled={sending}>
          {sending ? 'Connecting…' : 'Connect to ' + domain}
        </button>}
        <button className="secondary" data-testid="ohpp.registerapp.cancel" onClick={() => finish()} disabled={sending}>
          {error ? 'Close' : 'Don’t connect'}
        </button>
      </div>
    </section>
  )
}
