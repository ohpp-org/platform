import { branded } from '../provider'
import { useEffect, useRef, useState } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { api, client } from '../api/client'
import { useToast } from '../components/Toast'
import { ErrorState } from '../components/ErrorState'
import { PendingSkeleton } from '../components/Skeleton'
import { SaveChoiceForm, SavedChoices } from '../components/SavedChoices'
import { QuestionAnswer, type Answer, type PendingRequest } from '../components/QuestionAnswer'
import { readRecord, recordScope, ViewAnswer } from '../components/AnswerRecord'
import { focusOnMount, link, muted, plainText, primary, providerName, recordedMessage, Reference, secondary, surface, timestamp } from '../components/QuestionDetails'

const poll = 3000

type Inbox = PendingRequest[] | 'sign-in' | null

async function getInbox(signal: AbortSignal, checkPolicy: boolean): Promise<Inbox> {
  if (checkPolicy) {
    const { data, response } = await client.GET('/api/web-approvals/status', { signal, cache: 'no-store' })
    if (response.status === 401) return 'sign-in'
    if (!response.ok || !data) throw new Error('Status unavailable')
    if ((data as { enabled: boolean }).enabled !== true) return null
  }
  const { data, response } = await client.GET('/api/web-approvals/pending', { signal, cache: 'no-store' })
  if (response.status === 401) return 'sign-in'
  if (response.status === 403) return null
  if (!response.ok || !Array.isArray(data)) throw new Error('Questions unavailable')
  return (data as PendingRequest[]).map(request => request.requiresDevice ? {
    ...request, actionSummary: '', description: null, rationale: null,
    options: null, category: null, placeholder: null, delegatedTo: null,
  } : request)
}

export function Pending() {
  return (
    <div className="w-full space-y-6">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          {!branded && <p className="eyebrow mb-2"><bdi>{providerName}</bdi></p>}
          <h1 className="page-title" data-testid="ohpp.pending.heading">Questions</h1>
        </div>
        <a href="#saved-choices" className={`py-2 text-sm ${link}`}>Saved choices</a>
      </div>
      <BrowserPending />
      <SavedChoices />
    </div>
  )
}

type Outcome = 'sending' | 'assigning' | 'assigned' | 'sent' | 'rejected' | 'assignmentFailed' | 'uncertain' | 'conflict' | 'expired'
type Submission = { state: Outcome; appId: string; delegatedToMe?: boolean | null }
type Action = { answer: Answer } | { delegateUserId: string }

function BrowserPending() {
  const cache = useQueryClient()
  const [scope] = useState(recordScope)
  const pendingKey = ['web-approvals-pending', scope]
  const [outcomes, setOutcomes] = useState(new Map<string, Submission>())
  const busy = useRef(false)
  const sending = [...outcomes.values()].some(({ state }) => state === 'sending' || state === 'assigning')
  const inbox = useQuery({
    queryKey: pendingKey,
    // The pending endpoint checks eligibility on every poll. Recheck status
    // before loading the first list and after any access denial.
    queryFn: ({ signal }) => getInbox(signal, !Array.isArray(cache.getQueryData(pendingKey))),
    refetchInterval: poll,
    enabled: !sending && cache.getQueryData(pendingKey) !== 'sign-in',
    networkMode: 'always',
    staleTime: 0, gcTime: 0, retry: false,
  })

  function update({ id, appId, delegatedToMe }: PendingRequest, state?: Outcome) {
    setOutcomes(previous => {
      const next = new Map(previous)
      if (state) next.set(id, { state, appId, delegatedToMe })
      else next.delete(id)
      return next
    })
  }

  async function checkStatus(request: PendingRequest) {
    if (busy.current) return
    // Cancelling a refetch can restore a successful, pre-send list. Require
    // a new server response before enabling another review.
    const updates = () => cache.getQueryState(pendingKey)?.dataUpdateCount ?? 0
    const before = updates()
    const result = await inbox.refetch()
    if (!result.isSuccess || !Array.isArray(result.data) || updates() <= before || recordScope() !== scope) return
    const current = result.data?.find(item => item.id === request.id && item.appId === request.appId)
    if (current && !current.requiresDevice && (!current.delegatedTo || current.delegatedToMe)) update(request)
  }

  // Keep answers out of the mutation cache. Never replay a write on reconnect.
  async function submit(request: PendingRequest, action: Action) {
    const current = cache.getQueryData<Inbox>(pendingKey)
    if (busy.current || recordScope() !== scope || inbox.isError || !Array.isArray(current) || !current.includes(request)) return
    const id = request.id
    if (request.expiresAt && !(Date.parse(request.expiresAt) > Date.now())) {
      update(request, 'expired')
      return
    }
    const assign = 'delegateUserId' in action
    busy.current = true
    update(request, assign ? 'assigning' : 'sending')
    const params = { path: { requestId: id } }
    try {
      await cache.cancelQueries({ queryKey: pendingKey })
      if (recordScope() !== scope) return
      const { response } = assign
        ? await client.POST('/api/web-approvals/{requestId}/delegate', { params, body: action })
        : await client.POST('/api/web-approvals/{requestId}/resolve', { params, body: action.answer })
      if (recordScope() !== scope) return
      if (response.status === (assign ? 204 : 200)) {
        update(request, assign ? 'assigned' : 'sent')
        void cache.invalidateQueries({ queryKey: ['history'] })
        void cache.invalidateQueries({ queryKey: ['user-summary'] })
      } else if (response.status === 403 || response.status === 401) {
        cache.setQueryData(pendingKey, response.status === 401 ? 'sign-in' : null)
        update(request)
      } else if (response.status === 400 || response.status === 422) {
        update(request, assign ? 'assignmentFailed' : 'rejected')
      } else if (response.status === 410) {
        update(request, 'expired')
      } else {
        update(request, [404, 409].includes(response.status) ? 'conflict' : 'uncertain')
      }
    } catch {
      update(request, 'uncertain')
    } finally {
      busy.current = false
    }
  }

  if (recordScope() !== scope) return <p role="alert">Your session changed. Sign in again.</p>
  if (inbox.isPending) return <PendingSkeleton />
  if (inbox.data === 'sign-in') return (
    <div className="panel space-y-4">
      <p role="alert">We couldn’t confirm your session. Check History after signing in before trying again.</p>
      <a className="primary" href="/login">Sign in again</a>
    </div>
  )
  if (inbox.data === null) return <PhoneNotice retry={() => void inbox.refetch()} failed={inbox.isError} />

  const requests = Array.isArray(inbox.data) ? inbox.data : []
  const visible = requests.filter(request => !['sent', 'conflict', 'expired'].includes(outcomes.get(request.id)?.state ?? ''))
  const stale = inbox.isError || inbox.isPaused
  return (
    <>
      {stale && (
        <div role="alert" className="my-4">
          <ErrorState
            message={`Couldn’t refresh questions. Check your connection.${inbox.dataUpdatedAt ? ' Last updated ' + timestamp(inbox.dataUpdatedAt) : ''}`}
            onRetry={() => void inbox.refetch()}
          />
        </div>
      )}
      {[...outcomes].map(([id, outcome]) => {
        const { state } = outcome
        const current = requests.find(item => item.id === id)
        const unresolved = state === 'uncertain' && !current
        if (state === 'conflict' || unresolved || state === 'expired' || state === 'sent') {
          return <Result key={id} id={id} scope={scope} {...outcome} />
        }
        return null
      })}
      {!stale && visible.length === 0 && !sending && (
        <div className={`my-5 ${surface}`} data-testid="ohpp.pending.empty">
          <h2 className="text-lg font-semibold">No questions waiting</h2>
          {!branded && <p className={muted}>Questions from services you connect will appear here automatically.</p>}
          <a className={`mt-3 inline-block py-2 ${link}`} href="/register-app">Connect a service</a>
        </div>
      )}
      {visible.length > 0 && (
        <div className="divide-y divide-slate-300 dark:divide-slate-600">
          {visible.length > 1 && <p className="muted pb-4">{visible.length} questions waiting</p>}
          {visible.map(request => (
            <RequestCard
              key={JSON.stringify(request)} request={request} state={outcomes.get(request.id)?.state}
              locked={sending || stale}
              onDecision={action => void submit(request, action)}
              check={() => checkStatus(request)}
            />
          ))}
        </div>
      )}
      {inbox.data && <OwnResolverId />}
    </>
  )
}

function PhoneNotice({ retry, failed }: { retry: () => void; failed: boolean }) {
  const summary = useQuery({
    queryKey: ['user-summary'], queryFn: api.getUserSummary, retry: false, refetchInterval: 15000,
  })
  return (
    <div className={`mt-5 space-y-3 ${surface}`} data-testid="ohpp.pending.disabled-notice">
      <h2 className="text-xl font-semibold">{branded ? 'Open Saysoh on your registered device' : 'Open the app on your enrolled phone'}</h2>
      {typeof summary.data?.pendingCount === 'number' && <p>{summary.data.pendingCount} waiting</p>}
      <p className={muted}>You can’t answer or assign questions here while a device with a key is connected. If you’ve lost access, ask the service for a new question after setting up a replacement.</p>
      {failed && <p role="alert">Couldn’t refresh access.</p>}
      <button type="button" className={secondary} onClick={retry}>Check again</button>
    </div>
  )
}

function Result({ id, scope, state, appId, delegatedToMe }: Submission & { id: string; scope: string }) {
  const check = state === 'conflict' || state === 'uncertain'
  const status = useQuery({
    queryKey: ['question-outcome', scope, appId, id],
    queryFn: async () => {
      const { record } = await readRecord(scope, { requestId: id, appId })
      return ['Resolved', 'Expired', 'Cancelled'].includes(record.status) ? record.status : null
    },
    enabled: check, retry: false, gcTime: 0,
    refetchInterval: query => query.state.data || query.state.dataUpdateCount + query.state.errorUpdateCount >= 4 ? false : poll,
  })
  const recorded = state === 'sent' || status.data === 'Resolved'
  const message = state === 'sent' ? recordedMessage
    : state === 'expired' || status.data === 'Expired' ? 'Time ran out. Ask the service for a new question.'
    : status.data === 'Resolved' ? 'Already answered. Check with the service for the outcome.'
    : status.data === 'Cancelled' ? 'The question was cancelled.'
    : status.isFetching ? 'Checking the record…'
    : branded
      ? 'We couldn’t confirm what happened. Don’t send again. Check the status or contact the service.'
      : 'We couldn’t confirm the result. Check History or contact the service. Don’t send again.'
  return (
    <div className={`my-4 space-y-3 ${surface}`}>
      <p role="status" tabIndex={-1} ref={focusOnMount} className="font-semibold">{message}</p>
      <p className={muted}>From <bdi>{appId}</bdi>{!branded && <> · Provider <bdi>{providerName}</bdi></>}</p>
      <Reference id={id} />
      {recorded && delegatedToMe && <p className={muted}>The record is only available to the owner of this question.</p>}
      <div className="flex flex-wrap items-center gap-3">
        {recorded && !delegatedToMe && <ViewAnswer scope={scope} reference={{ requestId: id, appId }} />}
        {check && !status.data && <button type="button" data-testid={`ohpp.pending.check-status.${id}`} className={secondary} onClick={() => void status.refetch()}>Check status</button>}
        <a className={`inline-block py-2 ${link}`} href="/history">View History</a>
      </div>
    </div>
  )
}

function RequestCard({ request, state, locked, onDecision, check }: {
  request: PendingRequest
  state?: Outcome
  locked: boolean
  onDecision: (action: Action) => void
  check: () => Promise<void>
}) {
  const [closed, setClosed] = useState(false)
  const heading = useRef<HTMLHeadingElement>(null)
  const { id, appId, category, delegatedToMe, expiresAt } = request
  const assigned = !delegatedToMe && request.delegatedTo
  const owner = !delegatedToMe && !assigned && !request.masked && request.type.toLowerCase() === 'select'
    && !!request.options?.some(option => !option.freeText && option.key?.trim() && option.label?.trim())
    && new Set(request.options.map(option => option.key)).size === request.options.length
  const waiting = state === 'sending' || state === 'assigning'
  const uncertain = state === 'uncertain'
  const deadline = expiresAt ? Date.parse(expiresAt) : Infinity
  const [expired, setExpired] = useState(!(deadline > Date.now()))

  useEffect(() => {
    if (!Number.isFinite(deadline) || expired) return
    let timer: number
    function tick() {
      const remaining = deadline - Date.now()
      if (remaining <= 0) setExpired(true)
      else timer = window.setTimeout(tick, Math.min(remaining, 2147483647))
    }
    tick()
    return () => window.clearTimeout(timer)
  }, [deadline, expired])

  return (
    <article className="stage py-6 first:pt-0" data-testid={`ohpp.pending.card.${id}`} aria-labelledby={`question-${id}`}>
      <div className="bubble">
        <p className="font-semibold sm:text-lg">
          <bdi data-testid={`ohpp.pending.sender.${appId}`}>{request.appName || appId}</bdi> asks
        </p>
        {request.appName && request.appName !== appId && <p className="text-blue-50"><bdi>{appId}</bdi></p>}
        <h2 ref={heading} tabIndex={-1} className="page-title mb-3 mt-4 sm:mt-6" id={`question-${id}`}>
          <bdi>{request.requiresDevice ? 'Private question' : request.actionSummary}</bdi>
        </h2>
        {!request.requiresDevice && !closed && (request.description || request.rationale) && (
          <div className="space-y-2 whitespace-pre-line text-blue-50">
            {request.description && <p dir="auto">{plainText(request.description)}</p>}
            {request.rationale && <p dir="auto">{plainText(request.rationale)}</p>}
          </div>
        )}
        {expiresAt && <p className="mt-4 text-sm font-semibold">
          Reply by <time dateTime={expiresAt}>{timestamp(expiresAt)}</time>
        </p>}
      </div>
      <div className="space-y-4">
        {request.requiresDevice ? (
          <p className={muted} data-testid={`ohpp.pending.requires-device.${id}`}>
            {branded
              ? 'Open Saysoh on the device linked to this question. If you can’t use it, ask the service for a new question.'
              : 'This question requires your enrolled device. If it’s no longer available, ask the service for a new question.'}
          </p>
        ) : <>
          {delegatedToMe && <p className={muted} data-testid={`ohpp.pending.delegated-to-me.${id}`}>Delegated to you. You can answer once and can’t pass this question on.</p>}
          {waiting && <p role="status" className="font-semibold">{state === 'sending' ? 'Sending…' : 'Assigning…'}</p>}
          {assigned || state === 'assigned' ? (
            <p role="status" data-testid={`ohpp.pending.assigned.${id}`}>
              {branded
                ? <>Waiting for <bdi>{assigned || 'your delegate'}</bdi> to answer.</>
                : <>Assigned to delegate <bdi>{assigned}</bdi>. Waiting for their answer.</>}{' '}
              You can no longer answer this question.
            </p>
          ) : expired && !waiting && !uncertain ? (
            <p role="status">Time ran out. Ask the service for a new question.</p>
          ) : (
            <>
              {uncertain && (
                <div className="space-y-2" role="alert">
                  <p>
                    {branded
                      ? 'We couldn’t confirm your reply or assignment. Check the status before trying again.'
                      : 'We couldn’t check whether your answer or assignment arrived. Check status before sending again.'}
                  </p>
                  <button type="button" className={secondary} onClick={() => void check()}>Check status</button>
                </div>
              )}
              {state === 'rejected' && <p role="alert">
                {branded
                  ? 'Saysoh couldn’t accept this answer. Check it and try again.'
                  : 'The provider rejected this answer. Review it and try again.'}
              </p>}
              <fieldset aria-labelledby={`question-${id}`} className="min-w-0" disabled={locked || uncertain}>
                {closed ? (
                  <button type="button" className={secondary} data-testid="ohpp.pending.reopen" onClick={() => {
                    setClosed(false)
                    heading.current?.focus()
                  }}>{branded ? 'Reopen question' : 'Answer yourself'}</button>
                ) : (
                  <QuestionAnswer
                    key={request.masked && (locked || !!state) ? state ?? 'locked' : 'draft'}
                    request={request}
                    onEdit={() => heading.current?.focus()}
                    onSend={answer => onDecision({ answer })}
                    onClose={() => {
                      setClosed(true)
                      heading.current?.focus()
                    }}
                  >
                    {owner && (
                      <DelegateAssignmentForm
                        request={request}
                        onDelegate={onDecision}
                        isDelegating={state === 'assigning'}
                        delegateError={state === 'assignmentFailed' ? 'Could not assign this delegate. Check the ID and try again.' : null}
                      />
                    )}
                    {owner && !locked && !uncertain && appId.trim() && category?.trim() && (
                      <SaveChoiceForm
                        requestId={id} appId={appId} category={category}
                        options={request.options?.filter(option => option.key?.trim() && option.label?.trim() && !option.freeText) ?? []}
                      />
                    )}
                  </QuestionAnswer>
                )}
              </fieldset>
            </>
          )}
        </>}
        <div className="space-y-1">
          <Reference id={id} />
          <details className="text-sm">
            <summary className="w-fit cursor-pointer py-2 font-medium">Question details</summary>
            <p className={muted}>Asked {timestamp(request.createdAt)}{category && ` · ${category}`}</p>
            {!branded && <p className={muted}>The provider records the answer and how it was given. Only the service can confirm the outcome.</p>}
          </details>
        </div>
      </div>
    </article>
  )
}

/**
 * The signed-in user's own Resolver user ID, from POST /api/users/me
 * (CreateOrGetProfile returns the User record, whose `id` is the Resolver user UUID).
 * Owners share this ID so someone can assign a request to them.
 */
async function getMyResolverUserId(): Promise<string> {
  const { data, error } = await client.POST('/api/users/me')
  if (error) throw new Error('Failed to fetch your Resolver user ID')
  const id = (data as { id?: unknown } | undefined)?.id
  if (typeof id !== 'string' || !id) throw new Error('Resolver user ID missing from profile response')
  return id
}

// --- Own Resolver user ID (shareable so others can assign requests to you) ---

function OwnResolverId() {
  const [open, setOpen] = useState(false)
  const { data: userId, isError, refetch } = useQuery({
    queryKey: ['resolver-user-id'], queryFn: getMyResolverUserId, enabled: open, retry: false, gcTime: 0,
  })
  const { toast } = useToast()
  const [copied, setCopied] = useState(false)

  const copy = async (userId: string) => {
    try {
      await navigator.clipboard.writeText(userId)
      setCopied(true)
      toast(branded ? 'Saysoh ID copied.' : 'Your Resolver user ID copied.', 'success')
    } catch {
      toast('Select the ID to copy it manually.', 'error')
    }
  }

  return (
    <div className="my-4" data-testid="ohpp.pending.own-id">
      <button type="button" aria-expanded={open} data-testid="ohpp.pending.own-id.open" className={secondary} onClick={() => setOpen(!open)}>
        {open ? 'Hide my ID' : branded ? 'Show my Saysoh ID' : 'Share my ID to answer for someone else'}
      </button>
      {open && (
        <div className="mt-3 space-y-2">
          <p className={muted}>
            {branded
              ? 'Only share your Saysoh ID with someone you trust who also uses Saysoh. They can ask you to answer a question for them. The ID won’t give them access to your account.'
              : 'Only share your Resolver user ID with someone you trust on this provider. They can assign you a question. They can’t access your account.'}
          </p>
          {isError ? <ErrorState message="Couldn’t load your ID." onRetry={() => void refetch()} /> : !userId ? <p role="status">Loading ID…</p> : (
            <div className="flex flex-wrap items-center gap-2">
              <span
                className="font-mono text-sm break-all text-slate-800 dark:text-slate-100"
                data-testid="ohpp.pending.own-id.value"
              >
                {userId}
              </span>
              <button
                type="button"
                data-testid="ohpp.pending.own-id.copy"
                onClick={() => void copy(userId)}
                className={secondary}
              >
                {copied ? 'Copied' : branded ? 'Copy my Saysoh ID' : 'Copy my Resolver user ID'}
              </button>
            </div>
          )}
        </div>
      )}
    </div>
  )
}

// --- Delegate assignment (owner of a pending single-select request) ---

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

function DelegateAssignmentForm({
  request,
  onDelegate,
  isDelegating,
  delegateError,
}: {
  request: PendingRequest
  onDelegate: (input: { delegateUserId: string }) => void
  isDelegating: boolean
  delegateError: string | null
}) {
  const [open, setOpen] = useState(false)
  const { data: myUserId, isError, refetch } = useQuery({
    queryKey: ['resolver-user-id'], queryFn: getMyResolverUserId, enabled: open, retry: false, gcTime: 0,
  })
  const [delegateId, setDelegateId] = useState('')
  const [stage, setStage] = useState<'idle' | 'review'>('idle')
  const [validationError, setValidationError] = useState<string | null>(null)

  const inputId = `delegate-user-id-${request.id}`

  const review = () => {
    const candidate = delegateId.trim()
    if (!UUID_PATTERN.test(candidate)) {
      setValidationError(
        branded
          ? 'Ask them to copy their Saysoh ID from Questions on the web. Paste the whole ID here.'
          : 'Enter a valid Resolver user ID (a UUID, e.g. 22222222-2222-2222-2222-222222222222).',
      )
      setStage('idle')
      return
    }
    if (myUserId && candidate.toLowerCase() === myUserId.toLowerCase()) {
      setValidationError(branded ? 'That’s your own ID. Enter the other person’s Saysoh ID.' : 'You cannot assign this request to yourself. Enter another Resolver user ID.')
      setStage('idle')
      return
    }
    setValidationError(null)
    setStage('review')
  }

  const confirm = () => {
    if (stage === 'review' && myUserId && delegateId.trim().toLowerCase() !== myUserId.toLowerCase()) {
      onDelegate({ delegateUserId: delegateId.trim() })
    }
  }

  if (!open) {
    return (
      <div>
        <button
          type="button"
          data-testid={`ohpp.pending.delegate.open.${request.id}`}
          onClick={() => setOpen(true)}
          className="text-link min-h-11"
        >
          Let someone else answer
        </button>
      </div>
    )
  }

  return (
    <div className="pt-3 mt-3 border-t border-gray-100 dark:border-slate-700">
      <p className="text-sm font-medium text-gray-800 dark:text-slate-100 mb-1">
        {branded ? 'Who should answer?' : 'Assign this request to a delegate'}
      </p>
      <p className="text-sm text-gray-600 dark:text-slate-400 mb-3">
        {branded
          ? 'They’ll see the question, details, reasons, deadline and choices. Check their Saysoh ID with them directly. We can’t verify who owns it.'
          : 'They’ll see the question, details, reasons, deadline and choices. Use an ID from this provider. We can’t verify who owns the ID. Check it directly with the person before sharing.'}
      </p>
      {isError && <ErrorState message="Couldn’t check your ID." onRetry={() => void refetch()} />}

      <label htmlFor={inputId} className="block text-sm text-gray-700 dark:text-slate-300 mb-1">
        {branded ? 'Their Saysoh ID' : "Delegate's Resolver user ID"}
      </label>
      <div className="flex flex-wrap gap-2">
        <input
          id={inputId}
          data-testid={`ohpp.pending.delegate.input.${request.id}`}
          type="text"
          autoComplete="off"
          spellCheck={false}
          value={delegateId}
          onChange={(e) => {
            setStage('idle')
            setDelegateId(e.target.value)
            setValidationError(null)
          }}
          placeholder={branded ? 'Paste their Saysoh ID' : '22222222-2222-2222-2222-222222222222'}
          aria-invalid={validationError ? true : undefined}
          aria-describedby={validationError ? `${inputId}-error` : undefined}
          className="flex-1 w-full min-w-0 basis-56 border border-gray-300 dark:border-slate-600 rounded-md px-3 py-2 text-base font-mono focus:ring-2 focus:ring-blue-500 focus:border-blue-500 dark:bg-slate-800 dark:text-slate-100"
        />
        <button
          type="button"
          data-testid={`ohpp.pending.delegate.review.${request.id}`}
          onClick={review}
          disabled={isDelegating || !myUserId}
          className={primary}
        >
          Review assignment
        </button>
        <button
          type="button"
          data-testid={`ohpp.pending.delegate.cancel.${request.id}`}
          onClick={() => {
            setDelegateId('')
            setOpen(false)
            setStage('idle')
            setValidationError(null)
          }}
          disabled={isDelegating}
          className={secondary}
        >
          Cancel
        </button>
      </div>

      {validationError && (
        <p
          id={`${inputId}-error`}
          role="alert"
          className="text-sm text-red-700 dark:text-red-300 mt-2"
          data-testid={`ohpp.pending.delegate.validation-error.${request.id}`}
        >
          {validationError}
        </p>
      )}

      {stage === 'review' && (
        <div
          className="mt-4 border border-blue-200 dark:border-blue-700 bg-blue-50 dark:bg-blue-900/20 rounded-md p-4"
          data-testid={`ohpp.pending.delegate.confirm-panel.${request.id}`}
        >
          <p className="text-sm text-blue-900 dark:text-blue-100">
            {branded ? 'Let the person with Saysoh ID' : 'Assign this request to Resolver user'}{' '}
            <span className="font-mono break-all">{delegateId.trim()}</span>{branded ? ' answer?' : '?'}
          </p>
          <p className="text-sm text-blue-800 dark:text-blue-200 mt-2">
            They can submit one answer to <bdi>{request.appId}</bdi> and can’t pass this on.
            You’ll no longer be able to answer. You can’t take it back after assigning it.
          </p>
          {delegateError && (
            <p role="alert" className="text-sm text-red-700 dark:text-red-300 mt-2">
              {delegateError}
            </p>
          )}
          <div className="flex flex-wrap gap-2 mt-4">
            <button
              type="button"
              data-testid={`ohpp.pending.delegate.confirm.${request.id}`}
              onClick={confirm}
              disabled={isDelegating}
              className={primary}
            >
              {isDelegating ? 'Assigning…' : 'Confirm assignment'}
            </button>
            <button
              type="button"
              data-testid={`ohpp.pending.delegate.back.${request.id}`}
              onClick={() => setStage('idle')}
              disabled={isDelegating}
              className={secondary}
            >
              Back
            </button>
          </div>
        </div>
      )}
    </div>
  )
}
