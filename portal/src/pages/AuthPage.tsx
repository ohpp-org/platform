import { useEffect, useRef, useState } from 'react'
import { Link, useLocation, useNavigate } from '@tanstack/react-router'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { onboarding } from '../api/onboarding'
import { loginMarker, sessionSubject, setTokens } from '../auth/token'
import { InvitationStage, Provider, PublicPage } from '../components/Brand'
import { branded } from '../provider'
import { Recovery } from '../components/Recovery'
import { invitationHash, readInvitation } from '../invitation'

export function AuthPage({ register = false }: { register?: boolean }) {
  const attempt = useRef<symbol>()
  useEffect(() => () => { attempt.current = undefined }, [])
  const [error, setError] = useState('')
  const [loading, setLoading] = useState(false)
  const [recover, setRecover] = useState(false)
  const [sent, setSent] = useState(false)
  const options = useQuery({
    queryKey: ['auth-options'], retry: false,
    queryFn: async () => {
      const { data, response } = await onboarding.GET('/api/auth/options')
      if (response.status === 404) return false
      if (response.status !== 200 || typeof data?.emailSetup !== 'boolean') throw new Error()
      return data.emailSetup
    },
  })
  const emailOnly = (register && options.data) || recover
  const navigate = useNavigate()
  const client = useQueryClient()
  const hash = useLocation({ select: location => invitationHash(location.hash) })
  const preview = hash && readInvitation(hash)
  const mode = register ? 'register' : 'login'
  const title = recover ? 'Send reset link' : register ? 'Create account' : 'Sign in'

  async function submit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (attempt.current) return
    const submitted = attempt.current = Symbol()
    const marker = loginMarker()
    const form = new FormData(event.currentTarget)
    const email = String(form.get('email')).trim()
    setLoading(true)
    setError('')
    try {
      if (emailOnly) {
        const { response } = await onboarding.POST(recover ? '/api/auth/recover' : '/api/auth/register', { body: { email } })
        if (response.status === 202) setSent(true)
        else setError(branded ? 'We couldn’t request a password link. Try again later.' : 'Couldn’t request the email. Try again later or contact your provider.')
        return
      }
      const body = { email, password: String(form.get('password')) }
      const { data, response } = await onboarding.POST(register ? '/api/auth/register' : '/api/auth/login', { body })
      if (attempt.current !== submitted) return
      if (loginMarker() !== marker) {
        setError('Your session changed. Sign in again to continue.')
        return
      }
      if (response.status !== 200 || !data?.accessToken || !data.userId || sessionSubject(data.accessToken) !== data.userId) {
        if (response.status === 409) {
          setError('An account with that email already exists. Sign in or use a different email.')
        } else if (response.status === 401) {
          setError('Sign-in failed. Check your email and password, then try again.')
        } else {
          setError(branded ? 'We couldn’t finish. Check your details and try again.' : 'We couldn’t finish. Check your details and try again. If this continues, contact your provider.')
        }
        return
      }
      client.clear()
      setTokens(data.accessToken, data.refreshToken ?? '')
      await navigate({ to: hash ? '/register-app' : '/', hash, replace: true })
    } catch {
      setError(branded ? 'Can’t reach Saysoh. Check your connection and try again.' : 'Couldn’t reach your provider. Check your connection and try again.')
    } finally {
      if (attempt.current === submitted) {
        attempt.current = undefined
        setLoading(false)
      }
    }
  }

  return (
    <PublicPage>
      <InvitationStage>
        <div className="space-y-3">
          {!branded && <p className="eyebrow">{preview ? 'Connection invitation' : 'Your participation account'}</p>}
          <h1 className="page-title">
            {branded
              ? recover ? 'Reset your Saysoh password' : register ? 'Create your Saysoh account' : 'Sign in to Saysoh'
              : <>{recover ? 'Reset your password' : register ? 'Create your account' : 'Sign in'} <em>with your provider.</em></>}
          </h1>
          {!branded && <p className="muted"><Provider /></p>}
          {preview && (
            <p className="notice" data-testid="ohpp.auth.invitation">
              {preview.invitation
                ? <>{branded ? 'This invitation says it’s from' : 'This link claims to be from'} <bdi className="font-semibold">{preview.invitation.domain}</bdi>.{' '}
                  {branded ? 'We haven’t verified that address.' : 'The domain is not verified.'} Signing in won’t connect the service.</>
                : preview.error}
            </p>
          )}
        </div>
        <section className="space-y-4">
          {window.location.search === '?local-signout' && <p role="alert" className="notice">
            {branded
              ? 'You’re signed out of this browser. Saysoh couldn’t confirm that your session ended.'
              : 'Signed out on this browser. Your provider couldn’t confirm ending the session. Check active sessions with your provider.'}
          </p>}
          {sent ? <p role="status" className="notice" data-testid="ohpp.auth.check-email">
            {branded
              ? 'Check your email. If a link arrives, use it soon to set your password. Then come back to sign in. No email? Go back to sign in and choose Forgot password.'
              : 'Check your email. If eligible, you’ll get a short-lived link to set your password. Then return here to sign in. If it doesn’t arrive, try Forgot password or contact your provider.'}
          </p> : register && options.isError ? <button className="secondary" onClick={() => void options.refetch()}>{branded ? 'Try loading sign-up options again' : 'Retry provider check'}</button>
            : register && options.isPending ? <p role="status">{branded ? 'Loading sign-up options…' : 'Checking your provider…'}</p> :
          <form onSubmit={submit} className="space-y-4" aria-describedby={error ? 'auth-error' : undefined}>
            <label className="field">Email
              <input data-testid={`ohpp.${mode}.email`} type="email" name="email" autoComplete="email"
                autoCapitalize="none" spellCheck={false} required />
            </label>
            {emailOnly ? <p className="muted">
              {branded
                ? 'Enter your email to request a password link.'
                : 'Your provider will email a link so you can set your password.'}
            </p> :
            <label className="field">Password
              <input data-testid={`ohpp.${mode}.password`} type="password" name="password"
                autoComplete={register ? 'new-password' : 'current-password'} required />
            </label>}
            {error && <p id="auth-error" role="alert" className="problem" data-testid={`ohpp.${mode}.error`}>{error}</p>}
            <button className="primary w-full" data-testid={`ohpp.${mode}.submit`} disabled={loading}>
              {loading ? (emailOnly ? 'Requesting email…' : register ? 'Creating account…' : 'Signing in…') : title}
            </button>
          </form>}
          {!register && !loading && options.data && <button className="text-link" data-testid="ohpp.login.reset"
            onClick={() => { setError(''); setSent(false); setRecover(!recover) }}>
            {recover ? 'Back to sign in' : 'Forgot password?'}
          </button>}
          {!register && !recover && <p className="muted">
            {branded
              ? 'Refreshing this page or signing in on another tab signs you out here.'
              : 'Reloading or signing in on another tab ends this tab’s session.'}
          </p>}
          <div className="text-center">
            {!loading && <Link className="text-link" replace hash={hash} to={register ? '/login' : '/register'}
              data-testid={register ? 'ohpp.register.back-to-login' : 'ohpp.login.create-account'}>
              {register ? 'Already have an account? Sign in' : 'Create an account'}
            </Link>}
          </div>
          <details className="muted">
            <summary className="py-2" data-testid="ohpp.auth.help">{branded ? 'Can’t sign in?' : 'Can’t sign in or need a different provider?'}</summary>
            <Recovery />
            {!branded && <p className="mt-2">To use a different provider, return to the service and choose it there. Request a fresh invitation.</p>}
          </details>
        </section>
      </InvitationStage>
    </PublicPage>
  )
}
