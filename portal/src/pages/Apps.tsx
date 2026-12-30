import { branded } from '../provider'
import { useState } from 'react'
import { Link, useLocation } from '@tanstack/react-router'
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query'
import { api, type RegisteredApp } from '../api/client'
import { ConfirmDialog } from '../components/ConfirmDialog'
import { ErrorState } from '../components/ErrorState'
import { ListSkeleton } from '../components/Skeleton'
import { formatDate } from '../utils/time'

declare module '@tanstack/react-router' {
  interface HistoryState {
    checkConnection?: boolean
  }
}

export function Apps() {
  const checkConnection = useLocation({ select: location => location.state.checkConnection })
  const queryClient = useQueryClient()
  const [target, setTarget] = useState<RegisteredApp | null>(null)
  const { data, isLoading, isFetching, error, refetch } = useQuery({
    queryKey: ['registered-apps'],
    queryFn: api.getRegisteredApps,
    refetchOnMount: 'always', networkMode: 'always', retry: false,
  })
  const disconnect = useMutation({
    mutationFn: (service: RegisteredApp) => api.revokeApp(service.id),
    onSettled: () => Promise.all(['registered-apps', 'user-summary', 'web-approvals-pending'].map(key =>
      queryClient.invalidateQueries({ queryKey: [key] }))),
  })

  if (isLoading || (checkConnection && isFetching)) return <ListSkeleton count={2} />
  if (error) return <ErrorState message="We couldn’t load your services." onRetry={() => refetch()} />
  const services = data?.filter(service => service.isActive) ?? []

  return (
    <div className="reading">
      {!branded && <p className="eyebrow">Who can ask</p>}
      <h1 className="page-title" data-testid="ohpp.apps.heading">Connected services</h1>
      {checkConnection && <section role="status" className="notice space-y-2" data-testid="ohpp.apps.reconcile">
        <h2 className="text-xl">Check your connection</h2>
        <p>This list shows active services. An earlier connection can still appear here even if the latest invitation failed.</p>
        <p>Check with the service before trying again. If you still need to connect, get a fresh invitation.</p>
        <button type="button" className="text-link" onClick={() => void refetch()}>Refresh services</button>
      </section>}
      <p className="muted">
        {branded
          ? 'Check each service’s name and web address.'
          : 'Choose who can send you questions. Check the domain as well as the service name.'}
      </p>
      <Link className="primary" to="/register-app" data-testid="ohpp.apps.connect">Connect a service</Link>
      {disconnect.isError && <p role="alert" className="problem">
        {branded
          ? 'We couldn’t confirm the disconnection. Reopen Connected services and check the list before trying again.'
          : 'We couldn’t confirm the disconnection. Refresh this page before trying again.'}
      </p>}
      {disconnect.isSuccess && <p role="status" className="notice">{disconnect.variables.appId} disconnected.</p>}
      {!services.length && <section className="panel">
        <h2 className="text-lg font-semibold">No services connected</h2>
        <p className="muted mt-1">Get an invitation link from the service you want to use. You can review it before connecting.</p>
      </section>}
      {services.map(service => (
        <section key={service.id} data-testid={`ohpp.apps.card.${service.appId}`}
          className="panel flex flex-wrap items-center justify-between gap-4">
          <div className="min-w-0">
            <h2 className="text-lg font-semibold"><bdi>{service.appId}</bdi></h2>
            <p><bdi>{service.appName}</bdi></p>
            <p className="muted mt-1 text-sm">Connected {formatDate(service.registeredAt)}</p>
          </div>
          <button className="danger" data-testid={`ohpp.apps.revoke.${service.appId}`}
            onClick={() => { disconnect.reset(); setTarget(service) }} disabled={disconnect.isPending}
            aria-label={`Disconnect ${service.appId}`}>Disconnect</button>
        </section>
      ))}
      <ConfirmDialog open={!!target} onOpenChange={open => { if (!open) setTarget(null) }}
        title={`Disconnect ${target?.appId}?`}
        description={branded
          ? 'Disconnecting cancels waiting questions and stops new ones from this connection. Past records and anything already shared remain. Check Saved choices before reconnecting.'
          : 'This cancels outstanding questions from this connection and stops new ones. Previous records and information already shared with the service remain. Review any saved choices before reconnecting.'}
        confirmLabel="Disconnect" variant="danger" onConfirm={() => { if (target) disconnect.mutate(target) }} />
    </div>
  )
}
