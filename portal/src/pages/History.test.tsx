import { branded } from '../provider'
import { setTokens } from '../auth/token'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { act, render, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { api, type HistoryEntry } from '../api/client'
import { History } from './History'

const queryOverride = vi.hoisted(() => ({ current: undefined as unknown }))

vi.mock('@tanstack/react-query', async (importOriginal) => {
  const original = await importOriginal<typeof import('@tanstack/react-query')>()
  return {
    ...original,
    useQuery: (...args: Parameters<typeof original.useQuery>) =>
      queryOverride.current ?? original.useQuery(...args),
  }
})

vi.mock('../api/client', async (importOriginal) => {
  const original = await importOriginal<typeof import('../api/client')>()
  return { ...original, api: { ...original.api, getHistory: vi.fn(), getHistoryDetail: vi.fn() } }
})

const getHistory = vi.mocked(api.getHistory)
const detail = vi.mocked(api.getHistoryDetail)

function entry(id: string, status = 'Resolved'): HistoryEntry {
  return {
    id,
    requestId: `request-${id}`,
    appId: 'bank.test',
    appName: id === 'second' ? 'Insurance' : 'Bank',
    actionSummary: `Action ${id}`,
    type: 'Select',
    category: 'test',
    status,
    resolutionMethod: 'Web',
    createdAt: '2026-08-01T08:00:00Z',
    resolvedAt: '2026-08-01T08:01:00Z',
  }
}

function renderHistory() {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
  return render(<QueryClientProvider client={client}><History /></QueryClientProvider>)
}

describe('History', () => {
  beforeEach(() => {
    getHistory.mockReset()
    detail.mockReset()
    localStorage.clear()
    queryOverride.current = undefined
  })

  it('History_RendersLoadingState', async () => {
    let resolveHistory!: (value: Awaited<ReturnType<typeof api.getHistory>>) => void
    getHistory.mockReturnValue(new Promise((resolve) => { resolveHistory = resolve }))
    const { container } = renderHistory()

    expect(container.querySelectorAll('.animate-pulse')).not.toHaveLength(0)
    await act(async () => resolveHistory({ items: [], totalCount: 0, page: 1, pageSize: 20 }))
    expect(await screen.findByText(branded ? 'No questions yet' : 'No participation records yet')).toBeInTheDocument()
  })

  it('History_RendersErrorState', async () => {
    queryOverride.current = {
      data: undefined,
      isLoading: false,
      error: new Error('offline'),
      refetch: vi.fn(),
    }
    renderHistory()

    expect(screen.getByText('Failed to load history.')).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Try again' })).toBeInTheDocument()
  })

  it('History_RendersEmptyAndPopulatedStates', async () => {
    getHistory.mockResolvedValue({ items: [], totalCount: 0, page: 1, pageSize: 20 })
    const view = renderHistory()
    expect(await screen.findByText(branded ? 'No questions yet' : 'No participation records yet')).toBeInTheDocument()

    view.unmount()
    getHistory.mockResolvedValue({ items: [entry('first')], totalCount: 1, page: 1, pageSize: 20 })
    renderHistory()
    expect(await screen.findByText('Action first')).toBeInTheDocument()
    expect(screen.getByText(branded ? 'Bank (bank.test) · test' : 'Bank (bank.test) · Select · test')).toBeInTheDocument()
  })

  it('shows how each resolved request was answered without guessing unknown methods', async () => {
    const methods = ['AutoApproved', 'Delegated', 'WebApproval', 'Device', 'Unknown', null]
    const items = methods.map((resolutionMethod, index) => ({ ...entry(String(index)), resolutionMethod }))
    getHistory.mockResolvedValue({ items, totalCount: items.length, page: 1, pageSize: 20 })
    renderHistory()

    await screen.findByText('Action 0')
    const badges = screen.getAllByTestId(/^ohpp\.history\.method\./)
    expect(badges.map(badge => badge.textContent)).toEqual(branded ? [
      'Automatic reply', 'Answered by a delegate', 'Direct reply in a browser', 'Direct reply on a device',
    ] : [
      'Automatic rule', 'Delegated', 'Direct (browser)', 'Direct (device)',
    ])
  })

  it.each([false, true])('opens the matching request after reconnect, across pages (reversed = %s)', async reversed => {
    const same = entry('one')
    const rows = [
      { ...same, appRegistrationId: 'previous', answerSummary: 'Friday' },
      { ...same, id: 'two', requestId: 'request-two', appRegistrationId: 'new', answerSummary: 'Saturday' },
    ]
    if (reversed) rows.reverse()
    getHistory.mockImplementation(async (page = 1) => ({
      items: [rows[page - 1]], totalCount: 21, page, pageSize: 20,
    }))
    detail.mockImplementation(async requestId => ({
      ...rows.find(row => row.requestId === requestId)!, attestationPayload: 'signed evidence',
    }))
    const user = userEvent.setup()
    renderHistory()
    for (const row of rows) {
      const card = await screen.findByTestId(`ohpp.history.card.${row.requestId}`)
      const open = within(card).getByText(branded ? 'View record' : 'View this answer')
      await user.click(open)
      const dialog = within(screen.getByRole('dialog'))
      expect(await dialog.findByText(row.answerSummary)).toBeVisible()
      expect(dialog.getByText(row.requestId)).toBeVisible()
      expect(dialog.getByText('bank.test')).toBeVisible()
      const provider = branded ? 'Saysoh' : import.meta.env.VITE_PROVIDER_NAME?.trim() || window.location.host
      expect(dialog.getByText(provider)).toBeVisible()
      expect(detail).toHaveBeenLastCalledWith(row.requestId)
      expect(document.body).not.toHaveTextContent('signed evidence')
      await user.click(dialog.getByText('Show evidence'))
      expect(dialog.getByText('signed evidence')).toBeVisible()
      await user.keyboard('{Escape}')
      await waitFor(() => expect(open).toHaveFocus())
      if (row === rows[0]) await user.click(screen.getByRole('button', { name: 'Next' }))
    }
    expect(getHistory).toHaveBeenLastCalledWith(2, 20)
  })

  it.each(['requestId', 'appId', 'appRegistrationId', 'session', 'missing'])('rejects unrelated detail (%s)', async mismatch => {
    const row = { ...entry('one'), appRegistrationId: 'previous' }
    getHistory.mockResolvedValue({ items: [row], totalCount: 1, page: 1, pageSize: 20 })
    let finish!: (value: HistoryEntry) => void
    detail.mockReturnValue(new Promise(resolve => { finish = resolve }))
    const user = userEvent.setup()
    renderHistory()
    await user.click(await screen.findByText(branded ? 'View record' : 'View this answer'))
    if (mismatch === 'session') setTokens('new-login', 'refresh')
    await act(async () => finish(mismatch === 'missing' ? undefined! : {
      ...row, [mismatch]: 'different', answerSummary: 'Wrong answer',
    }))
    const dialog = within(screen.getByRole('dialog'))
    expect(await dialog.findByRole('alert')).toBeVisible()
    expect(document.body).not.toHaveTextContent('Wrong answer')
  })

  it.each([{ masked: true }, { requiresDevice: true }, { resolutionMethod: 'Delegated' }, { type: 'Text' }])(
    'never displays a restricted summary or evidence for %j', async restrictions => {
      const row = { ...entry('one'), ...restrictions, answerSummary: 'private value', attestationPayload: 'private proof' }
      getHistory.mockResolvedValue({ items: [row], totalCount: 1, page: 1, pageSize: 20 })
      detail.mockResolvedValue(row)
      renderHistory()
      await userEvent.click(await screen.findByText(branded ? 'View record' : 'View this answer'))
      const dialog = within(screen.getByRole('dialog'))
      expect(await dialog.findByText('Answer details unavailable here.')).toBeVisible()
      expect(dialog.queryByText('Show evidence')).toBeNull()
      expect(document.body).not.toHaveTextContent(/private (value|proof)/)
    },
  )

  it('History_FiltersByTextAndStatus', async () => {
    getHistory.mockResolvedValue({
      items: [entry('first'), entry('second', 'Pending')],
      totalCount: 2,
      page: 1,
      pageSize: 20,
    })
    const user = userEvent.setup()
    renderHistory()
    await screen.findByText('Action first')

    await user.type(screen.getByRole('searchbox'), 'Insurance')
    expect(screen.queryByText('Action first')).not.toBeInTheDocument()
    expect(screen.getByText('Action second')).toBeInTheDocument()

    await user.clear(screen.getByRole('searchbox'))
    await user.selectOptions(screen.getByRole('combobox'), 'Resolved')
    expect(screen.getByRole('combobox')).toHaveDisplayValue(branded ? 'Answered' : 'Resolved')
    await waitFor(() => expect(screen.queryByText('Action second')).not.toBeInTheDocument())
  })

  it('distinguishes matching questions by safe answer and reference, without searching private payloads', async () => {
    const twin = entry('one')
    const items = [
      { ...twin, answerSummary: 'Friday' },
      { ...twin, id: 'two', requestId: 'request-two', answerSummary: 'Decline', decisionPayload: 'secret' },
      { ...entry('typed'), type: 'Text', answerSummary: 'secret' },
      { ...entry('private'), masked: true, answerSummary: 'secret' },
      { ...entry('protected'), requiresDevice: true, answerSummary: 'secret' },
      { ...entry('old', 'Expired'), answerSummary: 'secret' },
      { ...entry('malformed'), answerSummary: { value: 'secret' } },
    ]
    getHistory.mockResolvedValue({ items, totalCount: items.length, page: 1, pageSize: 20 })
    const user = userEvent.setup()
    renderHistory()
    const search = await screen.findByRole('searchbox', { name: /Search/ })
    expect(screen.getByText('Friday')).toBeVisible()
    expect(screen.getByText('Decline')).toBeVisible()
    expect(document.body).not.toHaveTextContent('secret')
    await user.type(search, 'friday')
    expect(screen.getByText('request-one')).toBeVisible()
    expect(screen.queryByText('Decline')).toBeNull()
    await user.clear(search)
    await user.type(search, 'request-two')
    expect(screen.getByText('Decline')).toBeVisible()
    await user.clear(search)
    await user.type(search, 'secret')
    expect(screen.getByTestId('ohpp.history.clear-filters')).toBeVisible()
  })
})
