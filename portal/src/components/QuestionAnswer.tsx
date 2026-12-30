import { branded } from '../provider'
import { type ReactNode, useState } from 'react'
import type { components } from '../api/schema'
import { field, focusOnMount, muted, primary, providerName, secondary, timestamp } from './QuestionDetails'

export type Answer = components['schemas']['WebResolveRequest']

// The generated pending endpoint has no response schema yet.
export interface PendingRequest {
  id: string
  appId: string
  appName?: string
  category?: string | null
  requiresDevice?: boolean
  actionSummary: string
  description: string | null
  rationale: string | null
  type: string
  options: { key: string; label: string; freeText?: boolean }[] | null
  placeholder: string | null
  masked: boolean
  keyboard: string | null
  expiresAt: string | null
  createdAt: string
  delegatedTo?: string | null
  delegatedToMe?: boolean | null
}

function localInstant(value: string) {
  const instant = new Date(value)
  if (!Number.isFinite(instant.getTime())) return null
  // A local time skipped by daylight saving must not silently shift.
  const local = new Date(instant.getTime() - instant.getTimezoneOffset() * 60000)
  return local.toISOString().slice(0, 16) === value ? instant : null
}

const inputLabels = new Map([
  ['text', 'Your answer'], ['number', 'Number'], ['date', 'Date'], ['datetime', 'Date and time'],
])

export function QuestionAnswer({ request, children, onEdit, onSend, onClose }: {
  request: PendingRequest
  children?: ReactNode
  onEdit: () => void
  onSend: (answer: Answer) => void
  onClose: () => void
}) {
  const [reviewing, setReviewing] = useState(false)
  const [selected, setSelected] = useState<string[]>([])
  const [value, setValue] = useState('')
  const { appId, masked, placeholder, keyboard } = request
  const type = request.type.toLowerCase()
  const multi = type === 'multiselect'
  const choice = type === 'select' || multi
  const options = request.options ?? []
  const label = inputLabels.get(type)
  const instant = type === 'datetime' && value ? localInstant(value) : null
  const valid = type === 'datetime' ? !!instant
    : type === 'number' ? /^-?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?$/.test(value) && Number.isFinite(Number(value))
    : !!value.trim()
  const inputMode = type === 'number' ? 'decimal' : keyboard === 'numeric' || keyboard === 'number' ? 'numeric'
    : keyboard === 'email' || keyboard === 'url' || keyboard === 'tel' || keyboard === 'decimal' ? keyboard : undefined
  const unsupported = (request.delegatedToMe && type !== 'select')
    || (masked && type !== 'text' && type !== 'number')
    || (choice ? !options.length || new Set(options.map(option => option.key)).size !== options.length : !label)
  const close = <button type="button" className={secondary} data-testid="ohpp.pending.close" onClick={onClose}>{branded ? 'Discard draft' : 'Close without answering'}</button>

  const acknowledge = type === 'signature' && !request.delegatedToMe && !masked
  if (unsupported && !acknowledge) {
    return (
      <div className="space-y-3">
        <p className={muted}>
          This browser can’t send this answer format.
          {' '}Ask the service for another way to answer.
        </p>
        {type === 'signature' && <button disabled className={secondary} data-testid="ohpp.pending.signature.submit">Signature unavailable</button>}
        {close}
      </div>
    )
  }

  const names = selected.map(key => options.find(option => option.key === key)?.label)
  const answer: Answer = choice
    ? multi ? { selectedOptions: selected } : { selectedOption: selected[0] }
    : { value: acknowledge ? 'acknowledged' : instant?.toISOString() ?? value }
  const acknowledgement = (
    <p className={muted}>
      Acknowledge sends “acknowledged” to <bdi>{appId}</bdi> from this browser.
      It doesn’t create a handwritten or device signature.
    </p>
  )
  if (reviewing) {
    const summary = choice ? names.join(', ') : instant ? timestamp(instant.getTime()) : value
    return (
      <div className="space-y-4">
        <div className="panel space-y-4">
          <h3 tabIndex={-1} ref={focusOnMount} className="eyebrow">Review your answer</h3>
          {acknowledge ? acknowledgement : masked
            ? <p>
              {branded
                ? 'Answer hidden here. Saysoh and the service can read it.'
                : 'Answer hidden. Your provider and the service can read it.'}
            </p>
            : <p dir="auto" className="whitespace-pre-wrap text-3xl font-bold tracking-tight">{summary}</p>}
          <dl className="facts">
            <div><dt>Send to</dt><dd><bdi>{appId}</bdi></dd></div>
            <div><dt>{branded ? 'Through' : 'Via your provider'}</dt><dd><bdi>{providerName}</bdi></dd></div>
          </dl>
        </div>
        <p className="muted">The service receives your answer and how it was given. Only the service can confirm what happens next.</p>
        <div className="grid gap-2">
          <button type="button" className={secondary} onClick={() => {
            setReviewing(false)
            onEdit()
          }}>Edit answer</button>
          <button type="button" className={primary}
            data-testid={`ohpp.pending.${choice || acknowledge ? type : 'input'}.submit`}
            onClick={() => {
              setReviewing(false)
              onSend(answer)
            }}>{acknowledge ? 'Acknowledge' : 'Send answer'}</button>
          {close}
        </div>
      </div>
    )
  }

  return (
    <div className="space-y-4">
      {acknowledge ? acknowledgement : choice ? (
        <fieldset className="min-w-0 space-y-3">
          <legend className="mb-3 text-lg font-semibold">{multi ? 'Choose one or more' : 'Choose one answer'}</legend>
          {options.map(option => {
            const active = selected.includes(option.key)
            const disabled = !!option.freeText || !option.key?.trim() || !option.label?.trim()
            const style = `choice ${disabled ? 'cursor-not-allowed' : 'cursor-pointer'}`
            const content = <span><bdi>{option.label}</bdi>{disabled && <span className={muted}> · {option.freeText ? 'Extra text isn’t supported here' : 'Unavailable'}</span>}</span>
            return multi ? (
              <label key={option.key} className={style}>
                <input
                  type="checkbox" className="size-5 shrink-0 accent-[#184BEB]"
                  data-testid={`ohpp.pending.multioption.${option.key}`}
                  checked={active} disabled={disabled}
                  onChange={() => setSelected(active ? selected.filter(key => key !== option.key) : [...selected, option.key])}
                />
                {content}
              </label>
            ) : (
              <button
                type="button" key={option.key} className={style} disabled={disabled} aria-pressed={active}
                data-testid={`ohpp.pending.option.${option.key}`}
                onClick={() => setSelected([option.key])}
              >
                <span aria-hidden="true" className={`size-5 shrink-0 rounded-full border ${active ? 'border-[6px] border-[#184BEB] dark:border-blue-400' : 'border-slate-400'}`} />
                {content}
              </button>
            )
          })}
        </fieldset>
      ) : (
        <div className="space-y-2">
          <label className="block text-sm font-semibold">
            <span>{label}{type === 'datetime' && ` · ${Intl.DateTimeFormat().resolvedOptions().timeZone}`}</span>
            <input
              className={`mt-2 ${field}`}
              type={masked ? 'password' : type === 'datetime' ? 'datetime-local' : type}
              inputMode={inputMode} step={type === 'number' && !masked ? 'any' : undefined}
              data-testid="ohpp.pending.input.field" autoComplete={masked ? 'new-password' : 'off'}
              autoCapitalize="off" spellCheck={false} value={value} placeholder={placeholder ?? undefined}
              onChange={event => setValue(event.target.value)}
              aria-invalid={!!value && !valid}
            />
          </label>
          {masked && <p className={muted}>
            {branded
              ? 'Saysoh and the service can read this answer even though it’s hidden here. Never enter a password or sign-in code.'
              : 'Hidden on screen. Your provider and the service can read the answer. Never enter a password or sign-in code.'}
          </p>}
          {instant && <p className={muted}>You’ll send {timestamp(instant.getTime())}.</p>}
          {value && !valid && <p role="alert">Enter a valid {type === 'datetime' ? 'local date and time' : 'answer'}.</p>}
        </div>
      )}
      {!branded && <p className={muted}>Review your answer before sending.</p>}
      <div className="grid gap-2">
        <button
          type="button" className={primary} disabled={choice ? !selected.length : !acknowledge && !valid}
          data-testid="ohpp.pending.review" onClick={() => setReviewing(true)}
        >
          Review answer
        </button>
        {close}
      </div>
      {children && <div className="flex flex-wrap items-start justify-between gap-x-4">{children}</div>}
    </div>
  )
}
