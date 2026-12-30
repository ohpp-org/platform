import { branded } from '../provider'
import { useQuery } from '@tanstack/react-query'
import { Link } from '@tanstack/react-router'
import { api } from '../api/client'
import { signOut } from '../auth/token'
import { Provider } from '../components/Brand'
import { Recovery } from '../components/Recovery'
import { ErrorState } from '../components/ErrorState'

export function Settings() {
  const account = useQuery({ queryKey: ['user-summary'], queryFn: api.getUserSummary })

  return (
    <div className="reading">
      {!branded && <p className="eyebrow">Your details</p>}
      <h1 className="page-title" data-testid="ohpp.settings.heading">Account</h1>
      <section className="panel space-y-4">
        {account.isError ? (
          <ErrorState message="We couldn’t load your details." onRetry={() => account.refetch()} />
        ) : account.data ? (
          <div>
            <h2 className="muted text-sm">Email</h2>
            <p className="break-words text-xl font-semibold" data-testid="ohpp.settings.email"><bdi>{account.data.email}</bdi></p>
          </div>
        ) : <p role="status">Loading account…</p>}
        {!branded && <p data-testid="ohpp.settings.resolver-info">Your provider · <strong><Provider /></strong></p>}
        <button className="secondary" data-testid="ohpp.settings.logout"
          onClick={() => void signOut()}>
          Sign out of this browser
        </button>
      </section>
      <section className="panel space-y-4" data-testid="ohpp.settings.recovery">
        <h2 className="text-xl font-semibold">Lost your phone or account access?</h2>
        <p>
          {branded
            ? 'In Devices, revoke the lost phone. This won’t sign you out elsewhere. If a question needs that phone, ask the service for a new one.'
            : 'Review your devices and revoke the lost one. Revoking a device won’t sign you out of other sessions. Ask the service for a new question if one still needs the lost phone.'}
        </p>
        <Link className="primary" data-testid="ohpp.settings.devices" to="/devices">Manage devices</Link>
        <Recovery />
        <p className="muted text-sm">
          {branded
            ? 'You can’t change your email or close your account here.'
            : 'Your provider can also help you change your email or close your account.'}
        </p>
      </section>
      <section className="panel space-y-3">
        <h2 className="text-xl font-semibold">{branded ? 'Moving away from Saysoh' : 'Changing providers'}</h2>
        <p>
          {branded
            ? 'Check your connections and saved choices first. To use another provider, open a compatible app and reconnect each service. Your history, saved choices and device keys stay with Saysoh.'
            : 'Review your connections here first. Return to each service and link it again with your new provider. Your history, saved choices and device keys don’t move automatically.'}
        </p>
        <div className="actions">
          <Link className="text-link" data-testid="ohpp.settings.apps" to="/apps">Connected services</Link>
          <Link className="text-link" to="/pending" hash="saved-choices">Saved choices</Link>
        </div>
      </section>
    </div>
  )
}
