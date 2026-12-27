import { useState } from 'react'
import { Link, useLocation, useNavigate } from '@tanstack/react-router'
import { useQueryClient } from '@tanstack/react-query'
import { onboarding } from '../api/onboarding'
import { setTokens } from '../auth/token'
import { InvitationStage, Provider, PublicPage } from '../components/Brand'
import { Recovery } from '../components/Recovery'
import { invitationHash, readInvitation } from '../invitation'

export function AuthPage({ register = false }: { register?: boolean }) {
  const [error, setError] = useState('')
  const [loading, setLoading] = useState(false)
  const navigate = useNavigate()
  const client = useQueryClient()
  const hash = useLocation({ select: location => invitationHash(location.hash) })
  const preview = hash && readInvitation(hash)
  const mode = register ? 'register' : 'login'
  const title = register ? 'Create account' : 'Sign in'

  async function submit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = new FormData(event.currentTarget)
    const body = {
      email: String(form.get('email')).trim(),
      password: String(form.get('password')),
    }
    setLoading(true)
    setError('')
    try {
      const { data, response } = await onboarding.POST(register ? '/api/auth/register' : '/api/auth/login', { body })
      if (!data?.accessToken) {
        if (response.status === 409) {
          setError('An account with that email already exists. Sign in or use a different email.')
        } else if (response.status === 401) {
          setError('Sign-in failed. Check your email and password, then try again.')
        } else {
          setError('We couldn’t finish. Check your details and try again. If this continues, contact your provider.')
        }
        return
      }
      client.clear()
      setTokens(data.accessToken, data.refreshToken ?? '')
      await navigate({ to: hash ? '/register-app' : '/', hash, replace: true })
    } catch {
      setError('Couldn’t reach your provider. Check your connection and try again.')
    } finally {
      setLoading(false)
    }
  }

  return (
    <PublicPage>
      <InvitationStage>
        <div className="space-y-3">
          <p className="eyebrow">{preview ? 'Connection invitation' : 'Your participation account'}</p>
          <h1 className="page-title">{register ? 'Create your account' : 'Sign in'} <em>with your provider.</em></h1>
          <p className="muted"><Provider /></p>
          {preview && (
            <p className="notice" data-testid="ohpp.auth.invitation">
              {preview.invitation
                ? <>This link claims to be from <bdi className="font-semibold">{preview.invitation.domain}</bdi>. The domain is not verified. Signing in won’t connect the service.</>
                : preview.error}
            </p>
          )}
        </div>
        <section className="space-y-4">
          <form onSubmit={submit} className="space-y-4" aria-describedby={error ? 'auth-error' : undefined}>
            <label className="field">Email
              <input data-testid={`ohpp.${mode}.email`} type="email" name="email" autoComplete="email"
                autoCapitalize="none" spellCheck={false} required />
            </label>
            <label className="field">Password
              <input data-testid={`ohpp.${mode}.password`} type="password" name="password"
                autoComplete={register ? 'new-password' : 'current-password'} required />
            </label>
            {error && <p id="auth-error" role="alert" className="problem" data-testid={`ohpp.${mode}.error`}>{error}</p>}
            <button className="primary w-full" data-testid={`ohpp.${mode}.submit`} disabled={loading}>
              {loading ? (register ? 'Creating account…' : 'Signing in…') : title}
            </button>
          </form>
          <div className="text-center">
            {!loading && <Link className="text-link" replace hash={hash} to={register ? '/login' : '/register'}
              data-testid={register ? 'ohpp.register.back-to-login' : 'ohpp.login.create-account'}>
              {register ? 'Already have an account? Sign in' : 'Create an account'}
            </Link>}
          </div>
          <details className="muted">
            <summary className="py-2" data-testid="ohpp.auth.help">Can’t sign in or need a different provider?</summary>
            <Recovery />
            <p className="mt-2">To use a different provider, return to the service and choose it there. Request a fresh invitation.</p>
          </details>
        </section>
      </InvitationStage>
    </PublicPage>
  )
}
