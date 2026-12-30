import { type ReactNode } from 'react'
import * as Dialog from '@radix-ui/react-dialog'
import light from '../assets/saysoh.svg'
import dark from '../assets/saysoh-dark.svg'
import invitation from '../assets/invitation.svg'
import { branded, providerName } from '../provider'
import { ThemeToggle } from './ThemeToggle'

export const product = branded ? 'Saysoh' : 'Portal'

export function Logo() {
  if (!branded) return <span className="wordmark"><img width="34" height="34" src="/favicon.svg" alt="" />Portal</span>
  return (
    <span className="block w-32 sm:w-40">
      <img className="dark:hidden" src={light} alt={product} width="376" height="88" />
      <img className="hidden dark:block" src={dark} alt={product} width="376" height="88" />
    </span>
  )
}

export function Provider() {
  return <bdi>{providerName}{providerName !== window.location.host && <> · {window.location.host}</>}</bdi>
}

export function InvitationStage({ children }: { children: ReactNode }) {
  return (
    <div className={branded ? 'stage' : 'reading'}>
      {branded && <img className="scene" src={invitation} width="460" height="396" alt="" />}
      <div className="min-w-0 space-y-5">{children}</div>
    </div>
  )
}

export function PublicPage({ children }: { children: ReactNode }) {
  return (
    <div className="shell">
      <header className="masthead"><Logo /><ThemeToggle /></header>
      <main className="content">{children}</main>
      <Footer />
    </div>
  )
}

export function Footer() {
  return (
    <footer className="flex flex-wrap items-center justify-between gap-2 border-t border-slate-300 py-3 text-sm dark:border-slate-700">
      {!branded && <p className="muted">Provider · <Provider /></p>}
      <Dialog.Root>
        <Dialog.Trigger className="text-link min-h-11" data-testid="ohpp.about.open">About {product}</Dialog.Trigger>
        <Dialog.Portal>
          <Dialog.Overlay className="fixed inset-0 z-50 bg-slate-950/60 backdrop-blur-sm" />
          <Dialog.Content className="panel fixed left-1/2 top-1/2 z-50 max-h-[90dvh] w-[calc(100%-2rem)] max-w-md -translate-x-1/2 -translate-y-1/2 space-y-5 overflow-y-auto">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <Logo />
              <Dialog.Close className="secondary">Close</Dialog.Close>
            </div>
            <Dialog.Title className="text-2xl">About {product}</Dialog.Title>
            <Dialog.Description className="muted">
              {branded
                ? 'Saysoh records the reply. The service that asked decides what happens next.'
                : <>Use {product} to answer questions from services you choose. Your provider records each reply. The service decides what happens next.</>}
            </Dialog.Description>
            {branded ? (
              <>
                <p className="notice">This site · <strong><bdi>{window.location.host}</bdi></strong></p>
                <p>Saysoh uses the Open Human Participation Protocol (OHPP) so different services can ask you questions in one app. This app connects only to Saysoh.</p>
              </>
            ) : (
              <>
                <p className="notice">Your provider is <strong><Provider /></strong>.</p>
                <p>The Open Human Participation Protocol (OHPP) lets services ask questions across providers. You can choose another compatible provider and link your services there.</p>
              </>
            )}
            <p className="muted text-sm">
              {branded
                ? 'Anyone can build with OHPP. It doesn’t run or certify Saysoh.'
                : 'OHPP is the open standard. It doesn’t operate this app or certify your provider.'}
            </p>
          </Dialog.Content>
        </Dialog.Portal>
      </Dialog.Root>
    </footer>
  )
}
