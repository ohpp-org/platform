import { branded } from '../provider'
export { providerName } from '../provider'
export const recordedMessage = branded
  ? 'Saysoh recorded the answer. Check with the service to see if it received the answer and what happened next.'
  : 'Recorded by your provider. Check with the service for the outcome.'

export function focusOnMount(node: HTMLElement | null) {
  node?.focus()
}

export const surface = 'panel'
export const muted = 'muted text-[.938rem] leading-6'
export const primary = 'primary'
export const secondary = 'secondary'
export const field = 'block w-full min-w-0 rounded-xl border border-slate-300 bg-white p-3 text-base font-normal dark:border-slate-500 dark:bg-slate-900 dark:[color-scheme:dark]'
export const link = 'font-semibold text-[#184BEB] underline underline-offset-4 dark:text-blue-300'

const dateTime = new Intl.DateTimeFormat(undefined, {
  day: 'numeric', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit', timeZoneName: 'short',
})

export function timestamp(value: string | number) {
  const date = new Date(value)
  return Number.isFinite(date.getTime()) ? dateTime.format(date) : 'Time unavailable'
}

// Plain text only. Never create HTML, links or remote images from service content.
export function plainText(value: string) {
  return value
    .replace(/^ {0,3}(?:#{1,6}|>)\s+/gm, '')
    .replace(/^ {0,3}[-*+] /gm, '• ')
    .replace(/!?\[([^\]\n]*)\]\([^()\n]*\)/g, '$1')
    .replace(/(\*\*|__|~~|`)([^\n]+?)\1/g, '$2')
    .replace(/(^|\s)([*_])([^\n]+?)\2(?=\s|[.,!?]|$)/g, '$1$3')
}

export function Reference({ id }: { id: string }) {
  return <p className="text-xs leading-5 text-slate-600 dark:text-slate-300">Reference <bdi className="font-mono">{id}</bdi></p>
}
