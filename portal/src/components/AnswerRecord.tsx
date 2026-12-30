import { branded } from '../provider'
import { useEffect, useState } from 'react'
import * as Dialog from '@radix-ui/react-dialog'
import { api, type HistoryEntry } from '../api/client'
import { sessionId, sessionSubject } from '../auth/token'
import { link, muted, providerName, recordedMessage, Reference, secondary, timestamp } from './QuestionDetails'

export function recordScope() {
  return JSON.stringify([window.location.origin, sessionId(), sessionSubject()])
}

// Project before caching the list. The provider decides which answers may be
// shown. Never reconstruct one from a local draft, a decision or a signature.
export function receipt(entry: HistoryEntry & { masked?: boolean; requiresDevice?: boolean }) {
  const { id, requestId, appRegistrationId, appId, status, type, resolutionMethod, createdAt, resolvedAt } = entry
  if (!id || !requestId || !appId || !status || !type || !createdAt) throw new Error('Incomplete record')
  const restricted = entry.masked || entry.requiresDevice
  const publicChoice = !restricted && status === 'Resolved' && resolutionMethod?.toLowerCase() !== 'delegated'
    && ['select', 'multiselect'].includes(type.toLowerCase())
  return {
    id, requestId, appRegistrationId, appId, appName: entry.appName || appId,
    status, type, resolutionMethod, createdAt, resolvedAt,
    actionSummary: restricted ? 'Private question' : entry.actionSummary ?? 'Question hidden',
    category: restricted ? null : entry.category,
    answerSummary: publicChoice && typeof entry.answerSummary === 'string' ? entry.answerSummary.trim() : undefined,
  }
}

export type Receipt = ReturnType<typeof receipt>
type ReferenceKey = { requestId: string; appId: string; appRegistrationId?: string }

export async function readRecord(scope: string, { requestId, appId, appRegistrationId }: ReferenceKey) {
  if (recordScope() !== scope) throw new Error('Session changed')
  const entry = await api.getHistoryDetail(requestId)
  if (recordScope() !== scope || entry?.requestId !== requestId || entry.appId !== appId ||
      (appRegistrationId && entry.appRegistrationId !== appRegistrationId)) throw new Error('Record unavailable')
  const record = receipt(entry)
  const proof = record.answerSummary && typeof entry.attestationPayload === 'string' ? entry.attestationPayload : undefined
  return { record, proof }
}

const methodLabels = new Map([
  ['AutoApproved', branded ? 'Automatic reply' : 'Automatic rule'],
  ['Delegated', branded ? 'Answered by a delegate' : 'Delegated'],
  ['WebApproval', branded ? 'Direct reply in a browser' : 'Direct (browser)'],
  ['Device', branded ? 'Direct reply on a device' : 'Direct (device)'],
])

export function RecordedAnswer({ entry }: { entry: Receipt }) {
  const method = methodLabels.get(entry.resolutionMethod ?? '')
  return (
    <div className="my-4 rounded-xl bg-blue-50 p-4 dark:bg-blue-950/60">
      <p className="text-sm font-semibold text-blue-800 dark:text-blue-200">Recorded answer</p>
      {entry.answerSummary
        ? <p data-testid={`ohpp.history.answer.${entry.requestId}`} className="mt-1 whitespace-pre-wrap text-xl font-bold" dir="auto">{entry.answerSummary}</p>
        : <p className={muted}>Answer details unavailable here.</p>}
      <div className={`mt-2 flex flex-wrap gap-x-3 ${muted}`}>
        {method
          ? <span data-testid={`ohpp.history.method.${entry.requestId}`}>{method}</span>
          : <span>Method unavailable</span>}
        {entry.resolvedAt && <time dateTime={entry.resolvedAt}>{timestamp(entry.resolvedAt)}</time>}
      </div>
    </div>
  )
}

type RecordProps = { scope: string; reference: ReferenceKey }

export function ViewAnswer({ scope, reference }: RecordProps) {
  return (
    <Dialog.Root>
      <Dialog.Trigger className={secondary} data-testid={`ohpp.record.open.${reference.requestId}`}>{branded ? 'View record' : 'View this answer'}</Dialog.Trigger>
      <Dialog.Portal>
        <Dialog.Overlay className="fixed inset-0 z-50 bg-slate-950/60" />
        <Dialog.Content className="panel fixed left-1/2 top-1/2 z-50 max-h-[90dvh] w-[calc(100%-2rem)] max-w-lg -translate-x-1/2 -translate-y-1/2 space-y-4 overflow-y-auto">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <Dialog.Title className="text-xl font-bold">Answer record</Dialog.Title>
            <Dialog.Close className={secondary}>Close</Dialog.Close>
          </div>
          <Dialog.Description className={muted}>{branded ? 'What Saysoh recorded for this question' : 'Your provider’s record for this question'}</Dialog.Description>
          <Reference id={reference.requestId} />
          <RecordDetail scope={scope} reference={reference} />
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  )
}

// Mount only while the dialog is open. Discard the evidence on close and
// ignore in-flight replies after closing, switching account or changing rows.
function RecordDetail({ scope, reference }: RecordProps) {
  const [result, setResult] = useState<Awaited<ReturnType<typeof readRecord>> | null>()
  const [showProof, setShowProof] = useState(false)
  const [attempt, setAttempt] = useState(0)
  const { requestId, appId, appRegistrationId } = reference
  useEffect(() => {
    let active = true
    readRecord(scope, { requestId, appId, appRegistrationId })
      .then(value => { if (active) setResult(value.record.status === 'Resolved' ? value : null) })
      .catch(() => { if (active) setResult(null) })
    return () => { active = false }
  }, [scope, requestId, appId, appRegistrationId, attempt])

  if (result === null || recordScope() !== scope) return (
    <div className="space-y-3">
      <p role="alert">We couldn’t open this record. Check again later. Don’t resend your answer.</p>
      <button className={secondary} onClick={() => { setResult(undefined); setAttempt(attempt + 1) }}>Try again</button>
    </div>
  )
  if (!result) return <p role="status">Opening record…</p>
  const { record, proof } = result
  return (
    <div className="space-y-4">
      <dl className="grid gap-3 sm:grid-cols-2">
        <div><dt>Asked by</dt><dd><bdi>{record.appId}</bdi></dd></div>
        <div><dt>{branded ? 'Recorded by' : 'Provider'}</dt><dd><bdi>{providerName}</bdi></dd></div>
      </dl>
      <h3 className="text-lg font-semibold"><bdi>{record.actionSummary}</bdi></h3>
      <RecordedAnswer entry={record} />
      <p role="status">{recordedMessage}</p>
      {proof && (
        <div>
          <button type="button" className={`py-3 ${link}`} aria-expanded={showProof}
            onClick={() => setShowProof(!showProof)}>{showProof ? 'Hide' : 'Show'} evidence</button>
          {showProof && <>
            <p className={muted}>
              {branded
                ? 'Saysoh signed this record. This page doesn’t check the signature. A signature can’t tell you who was there.'
                : 'This is the provider’s signed record. This page doesn’t verify the signature or who was present.'}
            </p>
            <pre dir="ltr" className="mt-2 whitespace-pre-wrap break-all text-xs">{proof}</pre>
          </>}
        </div>
      )}
    </div>
  )
}
