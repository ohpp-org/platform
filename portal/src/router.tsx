import { branded } from './provider'
import { useLayoutEffect, useState } from 'react'
import { useQueryClient } from '@tanstack/react-query'
import {
  createRootRoute,
  createRoute,
  createRouter,
  Outlet,
  Link,
  redirect,
  useLocation,
} from '@tanstack/react-router'
import { Dashboard } from './pages/Dashboard'
import { History } from './pages/History'
import { Devices } from './pages/Devices'
import { Apps } from './pages/Apps'
import { Settings } from './pages/Settings'
import { AuthPage } from './pages/AuthPage'
import { invitationHash } from './invitation'
import { Pending } from './pages/Pending'
import { RegisterApp } from './pages/RegisterApp'
import { ProtocolLab } from './pages/ProtocolLab'
import { api, bindViewSession } from './api/client'
import { hasValidSession, signOut, sessionId, sessionSubject, startTokenRefreshTimer } from './auth/token'
import { Footer, Logo, product, PublicPage } from './components/Brand'
import { ThemeToggle } from './components/ThemeToggle'

const protocolLabEnabled = import.meta.env.VITE_ENABLE_PROTOCOL_LAB === 'true'

const rootRoute = createRootRoute({
  component: () => <Outlet />,
})

function AuthenticatedLayout() {
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false)

  const cache = useQueryClient()
  const [session] = useState(() => ({ id: sessionId(), subject: sessionSubject() }))
  const [ending, setEnding] = useState(false)
  const [changed, setChanged] = useState(false)
  const invitation = useLocation({ select: location =>
    location.pathname === '/register-app' ? invitationHash(location.hash) : '' })

  useLayoutEffect(() => {
    let active = true
    const stopRefresh = startTokenRefreshTimer()
    function check() {
      if (session.id && session.id === sessionId() && session.subject === sessionSubject()) return true
      // A refresh can finish after this layout has been replaced.
      if (!active) return false
      active = false
      stopRefresh()
      setChanged(true)
      cache.clear()
      return false
    }
    function end() {
      setEnding(true)
      check()
    }
    const unbind = bindViewSession(check)
    window.addEventListener('ohpp-signout', end)
    window.addEventListener('storage', check)
    window.addEventListener('pageshow', check)
    check()
    return () => {
      active = false
      stopRefresh()
      unbind()
      window.removeEventListener('ohpp-signout', end)
      window.removeEventListener('storage', check)
      window.removeEventListener('pageshow', check)
    }
  }, [cache, session])

  if (ending) return <PublicPage><p role="status">Signing out…</p></PublicPage>
  if (changed) return (
    <PublicPage>
      <section className="reading">
        <p role="alert" data-testid={invitation ? 'ohpp.registerapp.error' : 'ohpp.session.changed'}>
          Your account or session changed. Sign in again to continue.
        </p>
        <Link to="/login" replace hash={invitation} className="primary"
          data-testid={invitation ? 'ohpp.registerapp.sign-in' : 'ohpp.session.sign-in'}>Sign in again</Link>
      </section>
    </PublicPage>
  )

  const navLinks = [
    { to: '/pending', label: 'Questions' },
    { to: '/history', label: 'History' },
    { to: '/apps', label: 'Connected services' },
    { to: '/settings', label: 'Account' },
    { to: '/devices', label: 'Devices' },
    ...(protocolLabEnabled ? [{ to: '/protocol-lab' as const, label: 'Protocol Lab' }] : []),
    { to: '/register-app', label: '+ Connect' },
  ] as const

  return (
    <div className="shell">
      <a href="#main-content" data-testid="ohpp.nav.skip" className="skip-to-content"
        onClick={event => { event.preventDefault(); document.getElementById('main-content')?.focus() }}>
        Skip to content
      </a>
      <header>
        <nav aria-label="Main" className="masthead"
          onKeyDown={event => {
            if (event.key === 'Escape' && mobileMenuOpen) {
              setMobileMenuOpen(false)
              document.getElementById('menu-toggle')?.focus()
            }
          }}>
          <Link to="/" className="mr-auto" aria-label={product + ' home'} data-testid="ohpp.nav.home" onClick={() => setMobileMenuOpen(false)}>
            <span data-testid="ohpp.nav.link./"><Logo /></span>
          </Link>
          <div className="order-2 flex items-center gap-1 lg:order-3">
            <ThemeToggle />
            <button id="menu-toggle" data-testid="ohpp.nav.mobile-menu-toggle"
              className="nav-item lg:hidden" aria-expanded={mobileMenuOpen} aria-controls="navigation"
              onClick={() => setMobileMenuOpen(!mobileMenuOpen)}>
              {mobileMenuOpen ? 'Close' : 'Menu'}
            </button>
          </div>
          <div id="navigation" className={`${mobileMenuOpen ? 'flex' : 'hidden'} order-3 w-full flex-col pt-3 lg:order-2 lg:flex lg:w-auto lg:flex-row lg:flex-wrap lg:items-center lg:pt-0`}>
            {navLinks.map(link => (
              <Link key={link.to} to={link.to} className="nav-item" data-testid={`ohpp.nav.link.${link.to}`}
                onClick={() => setMobileMenuOpen(false)}>
                {link.label}
              </Link>
            ))}
            <button className="nav-item text-left" data-testid="ohpp.nav.logout"
              onClick={() => void signOut()}>
              Sign out
            </button>
          </div>
        </nav>
      </header>
      <main id="main-content" tabIndex={-1} className="content">
        <Outlet />
      </main>
      <Footer />
    </div>
  )
}

const authenticatedLayout = createRoute({
  getParentRoute: () => rootRoute,
  id: 'authenticated',
  beforeLoad: async ({ location }) => {
    if (!hasValidSession()) {
      const hash = location.pathname === '/register-app' ? invitationHash(location.hash) : ''
      throw redirect({ to: '/login', hash, replace: true })
    }
    // Ensure user exists in the resolver (idempotent — creates on first call)
    try {
      await api.createUser()
    } catch {
      // Non-fatal: user may already exist or resolver briefly unavailable
    }
  },
  component: AuthenticatedLayout,
})

const loginRoute = createRoute({ getParentRoute: () => rootRoute, path: '/login', component: AuthPage })
const registerRoute = createRoute({ getParentRoute: () => rootRoute, path: '/register', component: () => <AuthPage register /> })
const indexRoute = createRoute({ getParentRoute: () => authenticatedLayout, path: '/', component: Dashboard })
const pendingRoute = createRoute({ getParentRoute: () => authenticatedLayout, path: '/pending', component: Pending })
const historyRoute = createRoute({ getParentRoute: () => authenticatedLayout, path: '/history', component: History })
const devicesRoute = createRoute({ getParentRoute: () => authenticatedLayout, path: '/devices', component: Devices })
const appsRoute = createRoute({ getParentRoute: () => authenticatedLayout, path: '/apps', component: Apps })
const registerAppRoute = createRoute({ getParentRoute: () => authenticatedLayout, path: '/register-app', component: RegisterApp })
const settingsRoute = createRoute({ getParentRoute: () => authenticatedLayout, path: '/settings', component: Settings })


const routeTree = rootRoute.addChildren([
  loginRoute,
  registerRoute,
  authenticatedLayout.addChildren([
    indexRoute,
    pendingRoute,
    historyRoute,
    devicesRoute,
    appsRoute,
    registerAppRoute,
    settingsRoute,
    ...(protocolLabEnabled ? [createRoute({ getParentRoute: () => authenticatedLayout, path: '/protocol-lab', component: ProtocolLab })] : []),
  ]),
])

export const router = createRouter({
  routeTree,
  defaultErrorComponent: () => (
    <PublicPage>
      <section className="reading">
        {!branded && <p className="eyebrow">Something went wrong</p>}
        <h1 className="page-title" role="alert">We couldn’t open this page.</h1>
        <a className="primary" href="/">Back to home</a>
      </section>
    </PublicPage>
  ),
  defaultNotFoundComponent: () => (
    <PublicPage>
      <div className="reading" data-testid="ohpp.notfound">
        {!branded && <p className="eyebrow">404</p>}
        <h1 className="page-title">Page not found</h1>
        <p className="text-gray-600 dark:text-slate-400 text-sm">
          Check the address or start again from your home page.
        </p>
        <Link className="primary" to="/">Back to home</Link>
      </div>
    </PublicPage>
  ),
})

declare module '@tanstack/react-router' {
  interface Register {
    router: typeof router
  }
}
