import { branded } from '../provider'
// Only the operator can supply the support destination. Never append account
// details, request data or the current URL, which may carry an invitation.
function recoveryUrl() {
  const value = import.meta.env.VITE_RECOVERY_URL
  if (!value) return
  try {
    const url = new URL(value)
    if (url.protocol === 'https:' && !url.username && !url.password) return url
  } catch {
    // An absent or invalid link leaves the provider's support guidance available.
  }
}

export function Recovery() {
  const url = recoveryUrl()
  return (
    <div className="space-y-2">
      <p>
        {branded
          ? 'Only use recovery links you trust. Never share your password, invitation or answers.'
          : 'For a forgotten password or lost access, contact your provider through a known support channel. Never share your password, invitation or answers.'}
      </p>
      {url && <a href={url.href} className="text-link" target="_blank" rel="noopener noreferrer"
        referrerPolicy="no-referrer" data-testid="ohpp.auth.recover">{branded ? 'Get account help at' : 'Open recovery at'} <bdi>{url.host}</bdi> ↗</a>}
    </div>
  )
}
