import { branded } from '../provider'
import { useState, useMemo } from 'react'
import { useQuery } from '@tanstack/react-query'
import { api } from '../api/client'
import { receipt, type Receipt, RecordedAnswer, recordScope, ViewAnswer } from '../components/AnswerRecord'
import { ErrorState } from '../components/ErrorState'
import { ListSkeleton } from '../components/Skeleton'
import { field, link, muted, providerName, Reference, secondary, surface, timestamp } from '../components/QuestionDetails'
import { EmptyState } from '../components/EmptyState'

const PAGE_SIZE = 20
const answeredLabel = branded ? 'Answered' : 'Resolved'

export function History() {
  const [scope] = useState(recordScope)
  const [page, setPage] = useState(1)
  const [search, setSearch] = useState('')
  const [statusFilter, setStatusFilter] = useState<string>('all')

  const { data, isLoading, error, refetch } = useQuery({
    queryKey: ['history', scope, page],
    queryFn: async () => {
      const result = await api.getHistory(page, PAGE_SIZE)
      if (recordScope() !== scope) throw new Error('Session changed')
      return { totalCount: result.totalCount, items: result.items.map(receipt) }
    },
    staleTime: 0,
    gcTime: 0,
    retry: false,
    networkMode: 'always',
  })

  const filteredItems = useMemo(() => {
    if (!data?.items) return []
    let items = data.items

    if (search.trim()) {
      const q = search.trim().toLowerCase()
      items = items.filter(
        (e) =>
          e.requestId.toLowerCase().includes(q) ||
          e.answerSummary?.toLowerCase().includes(q) ||
          e.actionSummary.toLowerCase().includes(q) ||
          e.appName.toLowerCase().includes(q) ||
          e.appId.toLowerCase().includes(q)
      )
    }

    if (statusFilter !== 'all') {
      items = items.filter((e) => e.status === statusFilter)
    }

    return items
  }, [data?.items, search, statusFilter])

  if (isLoading) return <ListSkeleton count={4} />
  if (error || recordScope() !== scope) return <ErrorState message="Failed to load history." onRetry={() => refetch()} />

  const totalPages = Math.ceil((data?.totalCount ?? 0) / PAGE_SIZE)
  const hasFilters = search.trim() !== '' || statusFilter !== 'all'

  return (
    <div className="mx-auto w-full max-w-3xl">
      {!branded && <p className="eyebrow mb-3"><bdi>{providerName}</bdi></p>}
      <h1 className="page-title mb-4" data-testid="ohpp.history.heading">History</h1>
      <p className={muted}>
        {branded
          ? 'Check with the service to see if it received the answer and what happened next.'
          : 'Your provider’s records. Check with each service to find out whether it received your answer and what happened next.'}
      </p>

      {/* Search and filter bar */}
      {(data?.items.length ?? 0) > 0 && (
        <div className="my-5 flex flex-col gap-3 sm:flex-row sm:items-end">
          <label className="min-w-0 flex-1 space-y-1 text-sm font-semibold">
            <span>Search {totalPages > 1 ? 'this page' : 'history'}</span>
            <input
              type="search"
              autoComplete="off"
              spellCheck={false}
              data-testid="ohpp.history.search"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Service, question, answer or reference"
              className={field}
            />
          </label>
          <label className="space-y-1 text-sm font-semibold">
            <span>Status</span>
            <select
              aria-label="Filter by status"
              data-testid="ohpp.history.status-filter"
              value={statusFilter}
              onChange={(e) => setStatusFilter(e.target.value)}
              className={field}
            >
              <option value="all">All statuses</option>
              <option value="Resolved">{answeredLabel}</option>
              <option value="Pending">Pending</option>
              <option value="Expired">Expired</option>
              <option value="Cancelled">Cancelled</option>
            </select>
          </label>
        </div>
      )}

      {data?.items.length === 0 && !hasFilters && (
        <EmptyState
          icon="history"
          title={branded ? 'No questions yet' : 'No participation records yet'}
          description={branded ? undefined : 'Records from your connected services will appear here.'}
        />
      )}

      {hasFilters && filteredItems.length === 0 && (
        <div className="text-center py-8">
          <p className="text-gray-500 dark:text-slate-400 text-sm">No results match your filters.</p>
          <button
            data-testid="ohpp.history.clear-filters"
            onClick={() => { setSearch(''); setStatusFilter('all') }}
            className={link}
          >
            Clear filters
          </button>
        </div>
      )}

      <div className="space-y-4">
        {filteredItems.map((entry) => (
          <HistoryCard key={entry.requestId} scope={scope} entry={entry} />
        ))}
      </div>

      {/* Pagination controls */}
      {totalPages > 1 && (
        <div className="flex flex-wrap gap-2 items-center justify-between mt-6 pt-4 border-t border-gray-200 dark:border-slate-700">
          <button
            data-testid="ohpp.history.prev-page"
            onClick={() => setPage((p) => Math.max(1, p - 1))}
            disabled={page <= 1}
            className={secondary}
          >
            Previous
          </button>
          <span className="text-sm text-gray-500 dark:text-slate-400" data-testid="ohpp.history.page-indicator">
            Page {page} of {totalPages}
          </span>
          <button
            data-testid="ohpp.history.next-page"
            onClick={() => setPage((p) => Math.min(totalPages, p + 1))}
            disabled={page >= totalPages}
            className={secondary}
          >
            Next
          </button>
        </div>
      )}
    </div>
  )
}

function HistoryCard({ entry, scope }: { entry: Receipt; scope: string }) {
  const statusColor = {
    Resolved: 'bg-green-100 dark:bg-green-900/30 text-green-800 dark:text-green-200',
    Pending: 'bg-yellow-100 dark:bg-yellow-900/30 text-yellow-800 dark:text-yellow-200',
    Expired: 'bg-gray-100 dark:bg-slate-700 text-gray-800 dark:text-slate-200',
    Cancelled: 'bg-red-100 dark:bg-red-900/30 text-red-800 dark:text-red-200',
  }[entry.status] ?? 'bg-gray-100 dark:bg-slate-700 text-gray-800 dark:text-slate-200'

  return (
    <article data-testid={`ohpp.history.card.${entry.requestId}`} className={surface} aria-labelledby={`receipt-${entry.id}`}>
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <p className={muted}><bdi>{entry.appName && entry.appName !== entry.appId ? `${entry.appName} (${entry.appId})` : entry.appId}{!branded && ` · ${entry.type}`}{entry.category && ` · ${entry.category}`}</bdi></p>
        <span className={`rounded-full px-3 py-1 text-xs font-semibold ${statusColor}`}>{entry.status === 'Resolved' ? answeredLabel : entry.status}</span>
      </div>
      <h2 id={`receipt-${entry.id}`} className="mt-3 text-2xl"><bdi>{entry.actionSummary}</bdi></h2>
      {entry.status === 'Resolved' && <>
        <RecordedAnswer entry={entry} />
        <ViewAnswer scope={scope} reference={entry} />
      </>}
      <div className="mt-3 space-y-1">
        <p className={muted}>Asked {timestamp(entry.createdAt)}</p>
        <Reference id={entry.requestId} />
        <details className="text-sm">
          <summary className="w-fit cursor-pointer py-3 font-semibold">About this record</summary>
          {branded && <p className={muted}>Question type · <bdi>{entry.type}</bdi></p>}
          <p className={muted}>
            {branded
              ? 'Saysoh reports how the question was answered. This page doesn’t check signatures, identity or who was present.'
              : 'The provider reports how the question was answered. This page doesn’t verify signatures, identity or who was present.'}
          </p>
        </details>
      </div>
    </article>
  )
}
