// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { i18n } from '@lingui/core'
import { I18nProvider } from '@lingui/react'
import {
  act,
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
  within,
} from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { emptyForm } from '@/lib/card'
import { ContactPanel, type ContactCopy } from './panel'

const queries = vi.hoisted(() => ({
  contact: {} as Record<string, unknown>,
  books: {} as Record<string, unknown>,
  // The contacts the merge list offers.
  contacts: [] as Record<string, unknown>[],
}))

// The requests a save, a create, a delete, an unfriend and a merge make.
const mutations = vi.hoisted(() => ({
  create: { isPending: false, mutateAsync: vi.fn() },
  update: { isPending: false, mutateAsync: vi.fn() },
  delete: { isPending: false, mutateAsync: vi.fn() },
  remove: { isPending: false, mutateAsync: vi.fn() },
  invite: { isPending: false, mutateAsync: vi.fn() },
  preview: {
    isPending: false,
    variables: undefined as unknown,
    mutateAsync: vi.fn(),
  },
}))

vi.mock('@/hooks/useContacts', () => ({
  useContactQuery: () => queries.contact,
  useBooksQuery: () => queries.books,
  useContactsQuery: () => ({
    data: { contacts: queries.contacts, received: [], sent: [] },
  }),
  useInviteFriendMutation: () => mutations.invite,
  useRemoveFriendMutation: () => mutations.remove,
  useCreateContactMutation: () => mutations.create,
  useDeleteContactMutation: () => mutations.delete,
  useUpdateContactMutation: () => mutations.update,
  useMergePreviewMutation: () => mutations.preview,
}))
vi.mock('./add-dialog', () => ({ AddContactDialog: () => null }))
const failures = vi.hoisted(() => [] as unknown[])
const toasts = vi.hoisted(() => [] as { success?: unknown }[])
vi.mock('@mochi/web', async (actual) => {
  const real = await actual<typeof import('@mochi/web')>()
  return {
    ...real,
    toast: {
      ...real.toast,
      error: (message: unknown) => failures.push(message),
    },
    toastAction: (
      promise: Promise<unknown>,
      messages: { success?: unknown }
    ) => {
      toasts.push(messages)
      return promise
    },
  }
})

const book = {
  id: 'b1',
  fingerprint: 'f1',
  name: 'Contacts',
  count: 1,
  default: true,
  version: 1,
  created: 0,
  updated: 0,
}

const contact = {
  id: 'c1',
  book: 'b1',
  person: '',
  friend: false,
  name: 'Ada',
  directory: '',
  created: 0,
  updated: 0,
  card: [{ name: 'FN', params: {}, value: 'Ada' }],
  etag: 'e1',
}

const loaded = <T,>(data: T) => ({
  data,
  isLoading: false,
  error: null,
  refetch: vi.fn(),
})
const loading = {
  data: undefined,
  isLoading: true,
  error: null,
  refetch: vi.fn(),
}
// A query the panel never enables, the contact query on a new contact.
const disabled = {
  data: undefined,
  isLoading: false,
  error: null,
  refetch: vi.fn(),
}

const opened = vi.fn()
const copied = vi.fn()
const closed = vi.fn()

// A handle row looks its handle up, so the panel needs a query client.
const client = new QueryClient()

function panel(id?: string, start?: string, copy?: ContactCopy) {
  return (
    <QueryClientProvider client={client}>
      <I18nProvider i18n={i18n}>
        <ContactPanel
          id={id}
          book={start}
          copy={copy}
          onOpen={opened}
          onCopy={copied}
          onClose={closed}
        />
      </I18nProvider>
    </QueryClientProvider>
  )
}

function show(id?: string, start?: string, copy?: ContactCopy) {
  if (!id) queries.contact = disabled
  return render(panel(id, start, copy))
}

// Give the contact a birthday as stored.
function born(value: string, params: Record<string, string[]> = {}) {
  queries.contact = loaded({
    contact: {
      ...contact,
      card: [...contact.card, { name: 'BDAY', params, value }],
    },
  })
}

const name = () => screen.getByRole('textbox', { name: 'Name' })
const nickname = () => screen.getByRole('textbox', { name: 'Nickname' })

// One of the birthday's fields, by its name.
function field(label: 'Day' | 'Month' | 'Year') {
  return screen.getByRole(label === 'Month' ? 'combobox' : 'textbox', {
    name: label,
  })
}

// Opens the Add menu and answers the kinds it offers, in order.
function menu() {
  fireEvent.pointerDown(screen.getByRole('button', { name: 'Add' }), {
    button: 0,
    ctrlKey: false,
    pointerType: 'mouse',
  })
  return screen.getAllByRole('menuitem').map((item) => item.textContent)
}

// Adds a field from the Add menu.
function add(item: string) {
  menu()
  fireEvent.click(screen.getByRole('menuitem', { name: item }))
}

// Closes the Add menu without choosing.
function dismiss() {
  fireEvent.keyDown(screen.getByRole('menu'), { key: 'Escape' })
}

// Give the contact these properties after its name.
function holding(...card: { name: string; value: string }[]) {
  queries.contact = loaded({
    contact: {
      ...contact,
      card: [
        ...contact.card,
        ...card.map((property) => ({ ...property, params: {} })),
      ],
    },
  })
}

// Choose an item in a select.
function choose(select: HTMLElement, item: string) {
  fireEvent.keyDown(select, { key: 'Enter' })
  fireEvent.click(screen.getByRole('option', { name: item }))
}

// The updates sent, oldest first.
function updates() {
  return mutations.update.mutateAsync.mock.calls.map(
    (call) =>
      call[0] as {
        contact: string
        etag?: string
        source?: { id: string; etag?: string }
        properties?: { name: string; value: string }[]
        managed?: string[]
        book?: string
      }
  )
}

// The properties of one name in the last update sent.
function saved(property: string) {
  const sent = updates()
  return (sent[sent.length - 1]?.properties ?? []).filter(
    (p) => p.name === property
  )
}

beforeEach(() => {
  queries.contact = loaded({ contact })
  queries.books = loaded({ books: [book] })
  queries.contacts = []
  mutations.create.mutateAsync = vi
    .fn()
    .mockResolvedValue({ contact: { ...contact, id: 'c9', etag: 'e9' } })
  mutations.update.mutateAsync = vi
    .fn()
    .mockResolvedValue({ contact: { ...contact, etag: 'e2' } })
  mutations.delete.mutateAsync = vi.fn().mockResolvedValue({})
  mutations.remove.mutateAsync = vi.fn().mockResolvedValue({})
  mutations.invite.mutateAsync = vi.fn().mockResolvedValue({})
  mutations.preview.mutateAsync = vi.fn()
  failures.length = 0
  toasts.length = 0
  opened.mockReset()
  copied.mockReset()
  closed.mockReset()
})

afterEach(() => {
  vi.useRealTimers()
})

describe('ContactPanel', () => {
  it('opens in a side panel titled with the name, Copy, Merge and Delete in its header', () => {
    show('c1')
    const dialog = screen.getByRole('dialog')
    expect(screen.getByRole('heading', { name: 'Ada' })).toBeInTheDocument()
    for (const label of ['Copy', 'Merge', 'Delete contact', 'Close']) {
      expect(dialog).toContainElement(
        screen.getByRole('button', { name: label })
      )
    }
    expect(screen.queryByRole('button', { name: 'Save' })).toBeNull()
  })

  it('is titled with the name the list holds while the card loads', () => {
    queries.contact = loading
    queries.contacts = [contact]
    show('c1')
    expect(screen.getByRole('heading', { name: 'Ada' })).toBeInTheDocument()
  })

  it('saves a field when it is left, against the card it read', async () => {
    show('c1')
    add('Nickname')
    fireEvent.change(nickname(), { target: { value: 'Countess' } })
    fireEvent.focusOut(nickname())
    await waitFor(() => expect(updates()).toHaveLength(1))
    expect(updates()[0]).toMatchObject({
      contact: 'c1',
      etag: 'e1',
      book: 'b1',
    })
    expect(saved('NICKNAME')).toEqual([
      { name: 'NICKNAME', params: {}, value: 'Countess' },
    ])
  })

  it('names the handles and messaging addresses among what it manages, so a save holding none removes them', async () => {
    show('c1')
    add('Nickname')
    fireEvent.change(nickname(), { target: { value: 'Countess' } })
    fireEvent.focusOut(nickname())
    await waitFor(() => expect(updates()).toHaveLength(1))
    expect(updates()[0].managed).toEqual(
      expect.arrayContaining(['SOCIALPROFILE', 'IMPP'])
    )
    expect(saved('IMPP')).toEqual([])
  })

  it('saves once typing rests for a second, and not before', () => {
    vi.useFakeTimers()
    show('c1')
    add('Nickname')
    fireEvent.change(nickname(), { target: { value: 'Count' } })
    act(() => vi.advanceTimersByTime(900))
    fireEvent.change(nickname(), { target: { value: 'Countess' } })
    act(() => vi.advanceTimersByTime(900))
    expect(updates()).toHaveLength(0)
    act(() => vi.advanceTimersByTime(100))
    expect(updates()).toHaveLength(1)
    expect(saved('NICKNAME')[0].value).toBe('Countess')
  })

  it('saves nothing when a field is left unchanged', async () => {
    show('c1')
    add('Nickname')
    fireEvent.focusOut(nickname())
    await new Promise((resolve) => setTimeout(resolve, 20))
    expect(updates()).toHaveLength(0)
  })

  it('holds a change made during a save until it returns, then sends it with the etag it came back with', async () => {
    let finish: (value: unknown) => void = () => {}
    mutations.update.mutateAsync = vi
      .fn()
      .mockImplementationOnce(
        () => new Promise((resolve) => (finish = resolve))
      )
      .mockResolvedValue({ contact: { ...contact, etag: 'e3' } })
    show('c1')
    add('Nickname')
    fireEvent.change(nickname(), { target: { value: 'Count' } })
    fireEvent.focusOut(nickname())
    fireEvent.change(nickname(), { target: { value: 'Countess' } })
    fireEvent.focusOut(nickname())
    expect(updates()).toHaveLength(1)
    await act(async () => finish({ contact: { ...contact, etag: 'e2' } }))
    await waitFor(() => expect(updates()).toHaveLength(2))
    expect(updates()[1].etag).toBe('e2')
    expect(saved('NICKNAME')[0].value).toBe('Countess')
  })

  // A change saved as it is typed says so in the header: saving while it
  // goes, saved once back, nothing once the next is typed, and not saved
  // when the save fails.
  it('says in the header whether a change is saving or saved', async () => {
    let finish: (value: unknown) => void = () => {}
    mutations.update.mutateAsync = vi
      .fn()
      .mockImplementationOnce(
        () => new Promise((resolve) => (finish = resolve))
      )
    show('c1')
    expect(screen.queryByRole('status')).toBeNull()
    add('Nickname')
    fireEvent.change(nickname(), { target: { value: 'Count' } })
    fireEvent.focusOut(nickname())
    expect(screen.getByRole('status')).toHaveTextContent('Saving...')
    await act(async () => finish({ contact: { ...contact, etag: 'e2' } }))
    expect(screen.getByRole('status')).toHaveTextContent('Saved')
    fireEvent.change(nickname(), { target: { value: 'Countess' } })
    expect(screen.queryByRole('status')).toBeNull()
  })

  it('says a change is not saved when its save fails', async () => {
    mutations.update.mutateAsync = vi.fn().mockRejectedValue(new Error('down'))
    show('c1')
    add('Nickname')
    fireEvent.change(nickname(), { target: { value: 'Count' } })
    fireEvent.focusOut(nickname())
    await waitFor(() =>
      expect(screen.getByRole('status')).toHaveTextContent('Not saved')
    )
  })

  it('does not save a contact left with no name, and says it needs one', async () => {
    show('c1')
    fireEvent.change(name(), { target: { value: ' ' } })
    fireEvent.focusOut(name())
    expect(screen.getByText('Name is required')).toBeInTheDocument()
    await new Promise((resolve) => setTimeout(resolve, 20))
    expect(updates()).toHaveLength(0)
  })

  it('saves another address book at once', async () => {
    queries.books = loaded({
      books: [book, { ...book, id: 'b2', name: 'Work', default: false }],
    })
    show('c1')
    choose(screen.getByRole('combobox', { name: 'Address book' }), 'Work')
    await waitFor(() => expect(updates()).toHaveLength(1))
    expect(updates()[0].book).toBe('b2')
  })

  it('reloads the card when a save is refused as changed elsewhere', async () => {
    const fresh = {
      ...contact,
      etag: 'e5',
      card: [{ name: 'FN', params: {}, value: 'Ada Byron' }],
    }
    const query = loaded({ contact })
    query.refetch = vi.fn().mockResolvedValue({ data: { contact: fresh } })
    queries.contact = query
    mutations.update.mutateAsync = vi
      .fn()
      .mockRejectedValue(Object.assign(new Error('changed'), { status: 412 }))
    show('c1')
    add('Nickname')
    fireEvent.change(nickname(), { target: { value: 'Countess' } })
    fireEvent.focusOut(nickname())
    await waitFor(() => expect(name()).toHaveValue('Ada Byron'))
    // The card read holds no nickname; the one added stays, emptied.
    expect(nickname()).toHaveValue('')
    expect(failures).toHaveLength(1)
  })

  it('takes a newer card while nothing is edited', () => {
    const view = show('c1')
    queries.contact = loaded({
      contact: {
        ...contact,
        etag: 'e2',
        card: [
          { name: 'FN', params: {}, value: 'Ada' },
          { name: 'NICKNAME', params: {}, value: 'Countess' },
        ],
      },
    })
    view.rerender(panel('c1'))
    expect(nickname()).toHaveValue('Countess')
  })

  it('keeps what was typed when the friend switch changes only the etag, and saves against the new one', async () => {
    const view = show('c1')
    add('Nickname')
    fireEvent.change(nickname(), { target: { value: 'Countess' } })
    queries.contact = loaded({ contact: { ...contact, etag: 'e2' } })
    view.rerender(panel('c1'))
    expect(nickname()).toHaveValue('Countess')
    fireEvent.focusOut(nickname())
    await waitFor(() => expect(updates()).toHaveLength(1))
    expect(updates()[0].etag).toBe('e2')
  })

  it('keeps an edit when the card changes elsewhere, and saves it against the card it read', async () => {
    const view = show('c1')
    add('Nickname')
    fireEvent.change(nickname(), { target: { value: 'Countess' } })
    queries.contact = loaded({
      contact: {
        ...contact,
        etag: 'e2',
        card: [{ name: 'FN', params: {}, value: 'Ada Byron' }],
      },
    })
    view.rerender(panel('c1'))
    expect(nickname()).toHaveValue('Countess')
    fireEvent.focusOut(nickname())
    await waitFor(() => expect(updates()).toHaveLength(1))
    expect(updates()[0].etag).toBe('e1')
  })

  it('saves what was typed when it is closed', async () => {
    show('c1')
    add('Nickname')
    fireEvent.change(nickname(), { target: { value: 'Countess' } })
    fireEvent.click(screen.getByRole('button', { name: 'Close' }))
    await waitFor(() => expect(updates()).toHaveLength(1))
    expect(closed).toHaveBeenCalledTimes(1)
  })

  it('saves what was typed when the next contact takes its place', async () => {
    const view = show('c1')
    add('Nickname')
    fireEvent.change(nickname(), { target: { value: 'Countess' } })
    view.unmount()
    await waitFor(() => expect(updates()).toHaveLength(1))
    expect(saved('NICKNAME')[0].value).toBe('Countess')
  })

  it('shows the address book a contact is in when the contact arrives before the books', async () => {
    queries.books = loading
    const view = show('c1')
    expect(
      screen.getByRole('combobox', { name: 'Address book' })
    ).toHaveTextContent('')
    queries.books = loaded({ books: [book] })
    view.rerender(panel('c1'))
    await waitFor(() =>
      expect(
        screen.getByRole('combobox', { name: 'Address book' })
      ).toHaveTextContent('Contacts')
    )
  })

  it('shows the address book when the contact arrives after the books', async () => {
    queries.contact = loading
    const view = show('c1')
    expect(screen.queryByRole('combobox', { name: 'Address book' })).toBeNull()
    queries.contact = loaded({ contact })
    view.rerender(panel('c1'))
    await waitFor(() =>
      expect(
        screen.getByRole('combobox', { name: 'Address book' })
      ).toHaveTextContent('Contacts')
    )
  })

  it('opens a contact whose birthday is in the basic form', () => {
    born('19850412')
    show('c1')
    expect(field('Day')).toHaveValue('12')
    expect(field('Month')).toHaveTextContent('April')
    expect(field('Year')).toHaveValue('1985')
  })

  it('opens a contact whose birthday has no year with the year left empty', () => {
    born('--04-12')
    show('c1')
    expect(field('Day')).toHaveValue('12')
    expect(field('Month')).toHaveTextContent('April')
    expect(field('Year')).toHaveValue('')
  })

  it('saves a birthday entered without its year', async () => {
    show('c1')
    add('Birthday')
    fireEvent.change(field('Day'), { target: { value: '2' } })
    choose(field('Month'), 'October')
    fireEvent.focusOut(field('Day'))
    await waitFor(() => expect(saved('BDAY')).toHaveLength(1))
    expect(saved('BDAY')).toEqual([
      { name: 'BDAY', params: {}, value: '--1002' },
    ])
  })

  it('saves the other fields while the birthday is not yet a day, leaving the birthday it had', async () => {
    born('1985-04-12')
    show('c1')
    add('Nickname')
    fireEvent.change(field('Day'), { target: { value: '31' } })
    fireEvent.change(nickname(), { target: { value: 'Countess' } })
    fireEvent.focusOut(nickname())
    await waitFor(() => expect(updates()).toHaveLength(1))
    expect(saved('BDAY')).toEqual([
      { name: 'BDAY', params: {}, value: '1985-04-12' },
    ])
    expect(saved('NICKNAME')[0].value).toBe('Countess')
  })

  it('does not save a birthday that is not a day', async () => {
    show('c1')
    add('Birthday')
    fireEvent.change(field('Day'), { target: { value: '31' } })
    choose(field('Month'), 'April')
    fireEvent.focusOut(field('Day'))
    await new Promise((resolve) => setTimeout(resolve, 20))
    expect(updates()).toHaveLength(0)
    fireEvent.change(field('Day'), { target: { value: '30' } })
    fireEvent.focusOut(field('Day'))
    await waitFor(() => expect(updates()).toHaveLength(1))
  })

  it('keeps the day as typed while the birthday it makes comes back', () => {
    born('--04-12')
    show('c1')
    fireEvent.change(field('Day'), { target: { value: '05' } })
    expect(field('Day')).toHaveValue('05')
  })

  it('removes a birthday with its remove button, which is its only one', async () => {
    born('1985-04-12')
    show('c1')
    expect(screen.queryByRole('button', { name: 'Clear' })).toBeNull()
    fireEvent.click(screen.getByRole('button', { name: 'Remove birthday' }))
    expect(screen.queryByRole('group', { name: 'Birthday' })).toBeNull()
    fireEvent.focusOut(name())
    await waitFor(() => expect(updates()).toHaveLength(1))
    expect(saved('BDAY')).toEqual([])
  })

  it('shows a birthday it cannot read as written, until it is removed', async () => {
    born('circa 1800', { VALUE: ['text'] })
    show('c1')
    expect(screen.getByDisplayValue('circa 1800')).toHaveAttribute('readonly')
    expect(screen.queryByRole('textbox', { name: 'Day' })).toBeNull()
    fireEvent.click(screen.getByRole('button', { name: 'Remove birthday' }))
    expect(screen.queryByDisplayValue('circa 1800')).toBeNull()
    add('Birthday')
    expect(field('Day')).toHaveValue('')
    fireEvent.focusOut(field('Day'))
    await waitFor(() => expect(updates()).toHaveLength(1))
    expect(saved('BDAY')).toEqual([])
  })

  it('orders the birthday fields as the date format writes a date', () => {
    show('c1')
    add('Birthday')
    const group = screen.getByRole('group', { name: 'Birthday' })
    const parts = [field('Year'), field('Month'), field('Day')]
    for (const part of parts) expect(group).toContainElement(part)
    for (let index = 1; index < parts.length; index++) {
      expect(
        parts[index - 1].compareDocumentPosition(parts[index]) &
          Node.DOCUMENT_POSITION_FOLLOWING
      ).toBeTruthy()
    }
  })

  it('shows the friend switch under the nickname with no divider between, and the details under a heading', () => {
    holding(
      { name: 'NICKNAME', value: 'Countess' },
      { name: 'NOTE', value: 'Met at the Society' }
    )
    show('c1')
    const toggle = screen.getByRole('switch', { name: 'Mochi friend' })
    expect(
      nickname().compareDocumentPosition(toggle) &
        Node.DOCUMENT_POSITION_FOLLOWING
    ).toBeTruthy()
    // The form divides its sections, so one section means no line between.
    expect(toggle.closest('section')).toBe(nickname().closest('section'))
    expect(toggle.closest('section')).toContainElement(name())
    expect(screen.getByRole('heading', { name: 'Details' })).toBeInTheDocument()
  })

  it('offers every kind of value in one Add menu, and only the rows that exist', () => {
    show('c1')
    // THE POINT: one Add button, whatever the panel's width, where five
    // buttons wrapped onto a second line.
    expect(
      screen.queryByRole('button', {
        name: /^Add (email|telephone|address|handle|messaging address)$/,
      })
    ).toBeNull()
    expect(menu()).toEqual([
      'Email',
      'Telephone',
      'Address',
      'Handle',
      'Messaging address',
      'Nickname',
      'Birthday',
      'Organisation',
      'Title',
      'URL',
      'Note',
    ])
    // A line between the kinds a contact has several of and those it has one of.
    expect(
      screen.getByRole('menu').querySelectorAll('[role="separator"]')
    ).toHaveLength(1)
    expect(screen.queryByRole('textbox', { name: 'Emails' })).toBeNull()
    fireEvent.click(screen.getByRole('menuitem', { name: 'Telephone' }))
    expect(
      screen.getByRole('textbox', { name: 'Telephones' })
    ).toBeInTheDocument()
    expect(screen.queryByRole('textbox', { name: 'Emails' })).toBeNull()
  })

  it('adds each kind from the Add menu', () => {
    show('c1')
    const rows: [string, string][] = [
      ['Email', 'Emails'],
      ['Address', 'Street'],
      ['Handle', 'Handle'],
      ['Messaging address', 'Messaging address'],
    ]
    for (const [item, field] of rows) {
      expect(screen.queryByRole('textbox', { name: field })).toBeNull()
      menu()
      fireEvent.click(screen.getByRole('menuitem', { name: item }))
      expect(screen.getByRole('textbox', { name: field })).toBeInTheDocument()
    }
  })

  it("shows the address book in the header beside the contact's name, out of the form", () => {
    show('c1')
    const select = screen.getByRole('combobox', { name: 'Address book' })
    const header = select.closest('[data-slot="side-panel-header"]')
    expect(header).not.toBeNull()
    expect(header).toContainElement(
      screen.getByRole('heading', { name: contact.name })
    )
    expect(select.closest('form')).toBeNull()
    expect(screen.queryByText('Address book')).toBeNull()
  })

  it('puts the Add button below everything it adds, under no line of its own', () => {
    show('c1')
    add('Telephone')
    add('Note')
    const telephone = screen.getByRole('textbox', { name: 'Telephones' })
    const note = screen.getByRole('textbox', { name: 'Note' })
    const button = screen.getByRole('button', { name: 'Add' })
    for (const value of [telephone, note]) {
      expect(
        value.compareDocumentPosition(button) & Node.DOCUMENT_POSITION_FOLLOWING
      ).toBeTruthy()
    }
    // Outside the divided sections, so no line runs between it and the last.
    expect(button.closest('section')).toBeNull()
    expect(button.closest('.divide-y')).toBeNull()
  })

  it('shows only the name and its switches for a contact holding nothing else, under no Details heading', () => {
    show('c1')
    expect(name()).toHaveValue('Ada')
    expect(
      screen.getByRole('textbox', { name: 'Forename' })
    ).toBeInTheDocument()
    expect(screen.getByRole('textbox', { name: 'Surname' })).toBeInTheDocument()
    for (const label of ['Nickname', 'Organisation', 'Title', 'URL', 'Note']) {
      expect(screen.queryByRole('textbox', { name: label })).toBeNull()
    }
    expect(screen.queryByRole('group', { name: 'Birthday' })).toBeNull()
    expect(screen.queryByRole('heading', { name: 'Details' })).toBeNull()
    expect(screen.getByRole('dialog').querySelectorAll('section')).toHaveLength(
      1
    )
  })

  it('shows each field the card holds, with a remove button, and offers none of them in the Add menu', () => {
    born('1985-04-12')
    const card = (queries.contact as { data: { contact: typeof contact } }).data
      .contact.card
    holding(
      ...card.slice(1),
      { name: 'NICKNAME', value: 'Countess' },
      { name: 'ORG', value: 'Analytical Society' },
      { name: 'TITLE', value: 'Analyst' },
      { name: 'URL', value: 'https://ada.example' },
      { name: 'NOTE', value: 'Wrote the first program' }
    )
    show('c1')
    expect(nickname()).toHaveValue('Countess')
    expect(field('Year')).toHaveValue('1985')
    expect(screen.getByRole('textbox', { name: 'Organisation' })).toHaveValue(
      'Analytical Society'
    )
    expect(screen.getByRole('textbox', { name: 'Title' })).toHaveValue(
      'Analyst'
    )
    expect(screen.getByRole('textbox', { name: 'URL' })).toHaveValue(
      'https://ada.example'
    )
    expect(screen.getByRole('textbox', { name: 'Note' })).toHaveValue(
      'Wrote the first program'
    )
    expect(screen.getByRole('heading', { name: 'Details' })).toBeInTheDocument()
    for (const label of [
      'Remove nickname',
      'Remove birthday',
      'Remove organisation',
      'Remove job title',
      'Remove URL',
      'Remove note',
    ]) {
      expect(screen.getByRole('button', { name: label })).toBeInTheDocument()
    }
    expect(menu()).toEqual([
      'Email',
      'Telephone',
      'Address',
      'Handle',
      'Messaging address',
    ])
    expect(
      screen.getByRole('menu').querySelectorAll('[role="separator"]')
    ).toHaveLength(0)
  })

  it('takes a field out of the Add menu once added, and puts it back once removed', () => {
    show('c1')
    add('Note')
    expect(screen.getByRole('textbox', { name: 'Note' })).toBeInTheDocument()
    expect(menu()).not.toContain('Note')
    dismiss()
    fireEvent.click(screen.getByRole('button', { name: 'Remove note' }))
    expect(screen.queryByRole('textbox', { name: 'Note' })).toBeNull()
    expect(menu()).toContain('Note')
  })

  it('keeps a field shown when it is emptied, so it can be retyped', () => {
    holding({ name: 'NICKNAME', value: 'Countess' })
    show('c1')
    fireEvent.change(nickname(), { target: { value: '' } })
    expect(nickname()).toHaveValue('')
    expect(menu()).not.toContain('Nickname')
  })

  it('saves a removed field off the card', async () => {
    holding({ name: 'NOTE', value: 'Wrote the first program' })
    show('c1')
    fireEvent.click(screen.getByRole('button', { name: 'Remove note' }))
    fireEvent.focusOut(name())
    await waitFor(() => expect(updates()).toHaveLength(1))
    expect(saved('NOTE')).toEqual([])
  })

  it('removes an organisation with the units the card held under it', async () => {
    holding({ name: 'ORG', value: 'Analytical Society;Engines' })
    show('c1')
    expect(screen.getByRole('textbox', { name: 'Organisation' })).toHaveValue(
      'Analytical Society'
    )
    fireEvent.click(screen.getByRole('button', { name: 'Remove organisation' }))
    fireEvent.focusOut(name())
    await waitFor(() => expect(updates()).toHaveLength(1))
    expect(saved('ORG')).toEqual([])
  })

  it('keeps the unfriend dialog open when the request fails', async () => {
    queries.contact = loaded({
      contact: { ...contact, person: 'p1', friend: true },
    })
    mutations.remove.mutateAsync = vi.fn().mockRejectedValue(new Error('down'))
    show('c1')
    fireEvent.click(screen.getByRole('switch', { name: 'Mochi friend' }))
    await screen.findByText(/End your friendship with/)
    fireEvent.click(screen.getByRole('button', { name: /Unfriend/ }))
    await waitFor(() =>
      expect(mutations.remove.mutateAsync).toHaveBeenCalledTimes(1)
    )
    await new Promise((resolve) => setTimeout(resolve, 50))
    expect(screen.getByText(/End your friendship with/)).toBeInTheDocument()
  })

  it('invites an XMPP address through the account, and removes it once on', async () => {
    const entry = {
      account: 'x1',
      identifier: 'me@example.com',
      address: 'dave@example.org',
      subscription: 'none' as const,
      ask: false,
      pending: false,
    }
    queries.contact = loaded({ contact: { ...contact, xmpp: [entry] } })
    const view = show('c1')
    const toggle = screen.getByRole('switch', { name: 'XMPP contact' })
    expect(toggle).not.toBeChecked()
    fireEvent.click(toggle)
    await waitFor(() =>
      expect(mutations.invite.mutateAsync).toHaveBeenCalledWith({
        person: 'xmpp:dave@example.org',
        name: 'Ada',
        account: 'x1',
      })
    )
    view.unmount()
    queries.contact = loaded({
      contact: { ...contact, xmpp: [{ ...entry, ask: true }] },
    })
    show('c1')
    expect(screen.getByRole('switch', { name: 'XMPP contact' })).toBeChecked()
    expect(screen.getByText('Invited')).toBeInTheDocument()
    fireEvent.click(screen.getByRole('switch', { name: 'XMPP contact' }))
    await waitFor(() =>
      expect(mutations.remove.mutateAsync).toHaveBeenCalledWith({
        person: 'xmpp:dave@example.org',
        account: 'x1',
      })
    )
  })

  // An XMPP address on the user's contact list there, removed
  // from the card, asks whether to take them off the list too - keeping
  // them unless told - instead of leaving them there with no switch left.
  describe('removing an XMPP address on the contact list', () => {
    const listed = {
      account: 'x1',
      identifier: 'me@example.com',
      address: 'dave@example.org',
      subscription: 'both' as const,
      ask: false,
      pending: false,
    }
    const card = [
      { name: 'FN', params: {}, value: 'Ada' },
      { name: 'IMPP', params: {}, value: 'xmpp:dave@example.org' },
    ]
    // The question, among the dialogs: the panel is one too.
    const question = () =>
      screen
        .queryAllByRole('dialog')
        .find((dialog) => within(dialog).queryByText('dave@example.org'))

    it('takes them off the list when told', async () => {
      queries.contact = loaded({
        contact: { ...contact, card, xmpp: [listed] },
      })
      show('c1')
      fireEvent.click(
        screen.getByRole('button', { name: 'Remove messaging address' })
      )
      await waitFor(() => expect(question()).toBeDefined())
      fireEvent.click(
        within(question()!).getByRole('button', { name: 'Remove' })
      )
      await waitFor(() =>
        expect(mutations.remove.mutateAsync).toHaveBeenCalledWith({
          person: 'xmpp:dave@example.org',
          account: 'x1',
        })
      )
      expect(
        screen.queryByRole('textbox', { name: 'Messaging address' })
      ).toBeNull()
    })

    it('keeps them on the list otherwise, and the address still goes', async () => {
      queries.contact = loaded({
        contact: { ...contact, card, xmpp: [listed] },
      })
      show('c1')
      fireEvent.click(
        screen.getByRole('button', { name: 'Remove messaging address' })
      )
      await waitFor(() => expect(question()).toBeDefined())
      fireEvent.click(within(question()!).getByRole('button', { name: 'Keep' }))
      await waitFor(() =>
        expect(
          screen.queryByRole('textbox', { name: 'Messaging address' })
        ).toBeNull()
      )
      expect(mutations.remove.mutateAsync).not.toHaveBeenCalled()
    })

    it('asks, once the field is left, when the address is changed in it', async () => {
      queries.contact = loaded({
        contact: { ...contact, card, xmpp: [listed] },
      })
      // The saved card no longer names the address, so the contact read
      // after it no longer lists it either.
      mutations.update.mutateAsync = vi.fn().mockImplementation(async () => {
        queries.contact = loaded({
          contact: { ...contact, etag: 'e2', card: [card[0]], xmpp: [] },
        })
        return { contact: { ...contact, etag: 'e2' } }
      })
      show('c1')
      const field = screen.getByRole('textbox', { name: 'Messaging address' })
      fireEvent.focusOut(field)
      await new Promise((resolve) => setTimeout(resolve, 20))
      expect(question()).toBeUndefined()
      fireEvent.change(field, { target: { value: 'dave@example.com' } })
      fireEvent.focusOut(field)
      await waitFor(() => expect(question()).toBeDefined())
      fireEvent.click(
        within(question()!).getByRole('button', { name: 'Remove' })
      )
      await waitFor(() =>
        expect(mutations.remove.mutateAsync).toHaveBeenCalledWith({
          person: 'xmpp:dave@example.org',
          account: 'x1',
        })
      )
      expect(field).toHaveValue('dave@example.com')
    })

    // The list names an address bare, as the server reads a card's: an
    // xmpp: value with a resource or a query is the same address.
    for (const value of [
      'xmpp:dave@example.org/phone',
      'xmpp:Dave@example.org?message',
    ]) {
      const held = [card[0], { name: 'IMPP', params: {}, value }]

      it(`asks nothing when a field is left on a card holding ${value}`, async () => {
        queries.contact = loaded({
          contact: { ...contact, card: held, xmpp: [listed] },
        })
        show('c1')
        const field = screen.getByRole('textbox', {
          name: 'Messaging address',
        })
        fireEvent.focusOut(field)
        await new Promise((resolve) => setTimeout(resolve, 20))
        expect(question()).toBeUndefined()
      })

      it(`asks when ${value} is removed`, async () => {
        queries.contact = loaded({
          contact: { ...contact, card: held, xmpp: [listed] },
        })
        show('c1')
        fireEvent.click(
          screen.getByRole('button', { name: 'Remove messaging address' })
        )
        await waitFor(() => expect(question()).toBeDefined())
      })
    }

    it('asks about a changed address once', async () => {
      queries.contact = loaded({
        contact: { ...contact, card, xmpp: [listed] },
      })
      show('c1')
      const field = screen.getByRole('textbox', { name: 'Messaging address' })
      fireEvent.change(field, { target: { value: 'dave@example.com' } })
      fireEvent.focusOut(field)
      await waitFor(() => expect(question()).toBeDefined())
      fireEvent.click(within(question()!).getByRole('button', { name: 'Keep' }))
      await waitFor(() => expect(question()).toBeUndefined())
      fireEvent.focusOut(field)
      await new Promise((resolve) => setTimeout(resolve, 20))
      expect(question()).toBeUndefined()
      expect(mutations.remove.mutateAsync).not.toHaveBeenCalled()
    })

    it('asks nothing for an address not on the list', () => {
      queries.contact = loaded({
        contact: {
          ...contact,
          card,
          xmpp: [{ ...listed, subscription: 'none' as const }],
        },
      })
      show('c1')
      fireEvent.click(
        screen.getByRole('button', { name: 'Remove messaging address' })
      )
      expect(question()).toBeUndefined()
      expect(
        screen.queryByRole('textbox', { name: 'Messaging address' })
      ).toBeNull()
    })
  })

  // A switch moves when clicked, not once the server has answered and the
  // contact has been read again; a click meanwhile is not taken, and a
  // failure puts it back.
  describe('a switch on its way', () => {
    const entry = {
      account: 'x1',
      identifier: 'me@example.com',
      address: 'dave@example.org',
      subscription: 'none' as const,
      ask: false,
      pending: false,
    }

    it('shows where it was moved to until the change and the reload are done', async () => {
      let finish: (value: unknown) => void = () => {}
      mutations.invite.mutateAsync = vi
        .fn()
        .mockImplementation(() => new Promise((resolve) => (finish = resolve)))
      queries.contact = loaded({ contact: { ...contact, xmpp: [entry] } })
      show('c1')
      const toggle = screen.getByRole('switch', { name: 'XMPP contact' })
      fireEvent.click(toggle)
      expect(toggle).toBeChecked()
      fireEvent.click(toggle)
      expect(mutations.invite.mutateAsync).toHaveBeenCalledTimes(1)
      expect(mutations.remove.mutateAsync).not.toHaveBeenCalled()
      await act(async () => finish({}))
      expect(queries.contact.refetch).toHaveBeenCalled()
      // The stand-in server still holds the contact off, so it shows off.
      await waitFor(() => expect(toggle).not.toBeChecked())
    })

    it('goes back when the change fails', async () => {
      mutations.invite.mutateAsync = vi
        .fn()
        .mockRejectedValue(new Error('down'))
      queries.contact = loaded({ contact: { ...contact, xmpp: [entry] } })
      show('c1')
      const toggle = screen.getByRole('switch', { name: 'XMPP contact' })
      fireEvent.click(toggle)
      await waitFor(() => expect(toggle).not.toBeChecked())
      expect(queries.contact.refetch).not.toHaveBeenCalled()
    })

    it('moves the friend switch at once when inviting', async () => {
      let finish: (value: unknown) => void = () => {}
      mutations.invite.mutateAsync = vi
        .fn()
        .mockImplementation(() => new Promise((resolve) => (finish = resolve)))
      const before = loaded({ contact: { ...contact, person: 'p1' } })
      // The contact read again holds the invitation, whenever the list of
      // every contact (here never) answers.
      before.refetch.mockImplementation(async () => {
        queries.contact = loaded({
          contact: { ...contact, person: 'p1', invited: true },
        })
      })
      queries.contact = before
      show('c1')
      const toggle = screen.getByRole('switch', { name: 'Mochi friend' })
      fireEvent.click(toggle)
      expect(toggle).toBeChecked()
      await act(async () => finish({}))
      await waitFor(() => expect(before.refetch).toHaveBeenCalled())
      await act(async () => {})
      expect(toggle).toBeChecked()
      expect(screen.getByText('Invited')).toBeInTheDocument()
    })

    it('cancels an invitation the contact holds, and moves the switch off', async () => {
      mutations.remove.mutateAsync = vi.fn().mockResolvedValue({})
      const before = loaded({
        contact: { ...contact, person: 'p1', invited: true },
      })
      before.refetch.mockImplementation(async () => {
        queries.contact = loaded({ contact: { ...contact, person: 'p1' } })
      })
      queries.contact = before
      show('c1')
      const toggle = screen.getByRole('switch', { name: 'Mochi friend' })
      expect(toggle).toBeChecked()
      fireEvent.click(toggle)
      await waitFor(() =>
        expect(mutations.remove.mutateAsync).toHaveBeenCalledWith({
          person: 'p1',
        })
      )
      await waitFor(() => expect(before.refetch).toHaveBeenCalled())
      await act(async () => {})
      expect(toggle).not.toBeChecked()
    })
  })

  it('names the address and account of each XMPP switch once there are several', () => {
    const entry = {
      account: 'x1',
      identifier: 'me@example.com',
      address: 'dave@example.org',
      subscription: 'both' as const,
      ask: false,
      pending: false,
    }
    queries.contact = loaded({
      contact: {
        ...contact,
        xmpp: [entry, { ...entry, account: 'x2', identifier: 'me@other.net' }],
      },
    })
    show('c1')
    expect(
      screen.getAllByRole('switch', { name: 'XMPP contact' })
    ).toHaveLength(2)
    expect(
      screen.getByText('dave@example.org · me@other.net')
    ).toBeInTheDocument()
    expect(screen.queryByText('Invited')).toBeNull()
  })

  it('shows no XMPP switch for a contact without an XMPP address', () => {
    show('c1')
    expect(screen.queryByRole('switch', { name: 'XMPP contact' })).toBeNull()
  })

  it('deletes the contact once confirmed, and closes', async () => {
    show('c1')
    fireEvent.click(screen.getByRole('button', { name: 'Delete contact' }))
    fireEvent.click(await screen.findByRole('button', { name: /^Delete$/ }))
    await waitFor(() => expect(closed).toHaveBeenCalledTimes(1))
    expect(mutations.delete.mutateAsync).toHaveBeenCalledWith({
      contact: 'c1',
    })
    expect(updates()).toHaveLength(0)
  })
})

describe('ContactPanel making a contact', () => {
  it('puts a new contact in the default book', async () => {
    show()
    await waitFor(() =>
      expect(
        screen.getByRole('combobox', { name: 'Address book' })
      ).toHaveTextContent('Contacts')
    )
  })

  it('puts a new contact in the book it was started from', async () => {
    queries.books = loaded({
      books: [book, { ...book, id: 'b2', name: 'Work', default: false }],
    })
    show(undefined, 'b2')
    await waitFor(() =>
      expect(
        screen.getByRole('combobox', { name: 'Address book' })
      ).toHaveTextContent('Work')
    )
  })

  it('has no friend switch, Copy, Merge or Delete, and saves nothing until Create', async () => {
    show()
    expect(screen.queryByRole('switch')).toBeNull()
    for (const label of ['Copy', 'Merge', 'Delete contact']) {
      expect(screen.queryByRole('button', { name: label })).toBeNull()
    }
    expect(screen.getByRole('button', { name: 'Create' })).toBeDisabled()
    fireEvent.change(name(), { target: { value: 'Grace' } })
    fireEvent.focusOut(name())
    await new Promise((resolve) => setTimeout(resolve, 20))
    expect(updates()).toHaveLength(0)
    expect(mutations.create.mutateAsync).not.toHaveBeenCalled()
  })

  it('holds Create while the birthday is not a day', () => {
    show()
    fireEvent.change(name(), { target: { value: 'Grace' } })
    expect(screen.getByRole('button', { name: 'Create' })).toBeEnabled()
    add('Birthday')
    fireEvent.change(field('Day'), { target: { value: '31' } })
    choose(field('Month'), 'April')
    expect(screen.getByRole('button', { name: 'Create' })).toBeDisabled()
  })

  it('lets Create go ahead once a birthday that is not a day is removed', () => {
    show()
    fireEvent.change(name(), { target: { value: 'Grace' } })
    add('Birthday')
    fireEvent.change(field('Day'), { target: { value: '31' } })
    choose(field('Month'), 'April')
    expect(screen.getByRole('button', { name: 'Create' })).toBeDisabled()
    fireEvent.click(screen.getByRole('button', { name: 'Remove birthday' }))
    expect(screen.getByRole('button', { name: 'Create' })).toBeEnabled()
  })

  it('opens with only the name fields and Add', () => {
    show()
    expect(screen.queryByRole('textbox', { name: 'Nickname' })).toBeNull()
    expect(screen.queryByRole('group', { name: 'Birthday' })).toBeNull()
    expect(screen.queryByRole('heading', { name: 'Details' })).toBeNull()
    expect(screen.getByRole('button', { name: 'Add' })).toBeInTheDocument()
  })

  it('creates the contact with Create and then closes', async () => {
    show()
    await waitFor(() =>
      expect(
        screen.getByRole('combobox', { name: 'Address book' })
      ).toHaveTextContent('Contacts')
    )
    fireEvent.change(name(), { target: { value: 'Grace' } })
    add('Nickname')
    fireEvent.change(nickname(), { target: { value: 'Amazing' } })
    fireEvent.click(screen.getByRole('button', { name: 'Create' }))
    await waitFor(() => expect(closed).toHaveBeenCalledTimes(1))
    expect(opened).not.toHaveBeenCalled()
    const request = mutations.create.mutateAsync.mock.calls[0][0] as {
      properties: { name: string; value: string }[]
      managed: string[]
      book: string
      source?: string
    }
    expect(request.book).toBe('b1')
    // A copy starts from its original's card, so what the form left out
    // must be named to be left out of the copy.
    expect(request.managed).toEqual(
      expect.arrayContaining(['SOCIALPROFILE', 'IMPP'])
    )
    expect(request.source).toBeUndefined()
    expect(request.properties.map((p) => [p.name, p.value])).toEqual([
      ['FN', 'Grace'],
      ['NICKNAME', 'Amazing'],
    ])
  })
})

describe('ContactPanel copying', () => {
  it('saves the card, then opens the copy as a new contact, making nothing', async () => {
    show('c1')
    add('Nickname')
    fireEvent.change(nickname(), { target: { value: 'Countess' } })
    fireEvent.click(screen.getByRole('button', { name: 'Copy' }))
    await waitFor(() => expect(copied).toHaveBeenCalledTimes(1))
    // What was typed is saved to the card the copy is made from.
    expect(updates()).toHaveLength(1)
    const copy = copied.mock.calls[0][0] as ContactCopy
    expect(copy.source).toBe('c1')
    expect(copy.book).toBe('b1')
    expect(copy.form.name).toBe('Ada')
    expect(copy.form.nickname).toBe('Countess')
    expect(mutations.create.mutateAsync).not.toHaveBeenCalled()
    expect(opened).not.toHaveBeenCalled()
  })

  it('opens a copy showing the fields the original filled, and only those', () => {
    show(undefined, undefined, {
      source: 'c1',
      form: { ...emptyForm(), name: 'Ada', nickname: 'Countess' },
      book: 'b1',
    })
    expect(nickname()).toHaveValue('Countess')
    expect(screen.queryByRole('group', { name: 'Birthday' })).toBeNull()
    expect(screen.queryByRole('textbox', { name: 'Note' })).toBeNull()
  })

  it('opens a copy as a new contact filled from the original, and makes it with Create', async () => {
    show('c1')
    fireEvent.click(screen.getByRole('button', { name: 'Copy' }))
    await waitFor(() => expect(copied).toHaveBeenCalledTimes(1))
    cleanup()
    show(undefined, undefined, copied.mock.calls[0][0] as ContactCopy)
    expect(
      screen.getByRole('heading', { name: 'New contact' })
    ).toBeInTheDocument()
    expect(name()).toHaveValue('Ada')
    fireEvent.click(screen.getByRole('button', { name: 'Create' }))
    await waitFor(() => expect(closed).toHaveBeenCalledTimes(1))
    const request = mutations.create.mutateAsync.mock.calls[0][0] as {
      properties: { name: string; value: string }[]
      book: string
      source?: string
    }
    expect(request.source).toBe('c1')
    expect(request.book).toBe('b1')
    expect(request.properties.map((p) => p.value)).toEqual(['Ada'])
  })

  it("makes a copy in the original's address book", async () => {
    queries.books = loaded({
      books: [
        book,
        { ...book, id: 'b2', fingerprint: 'f2', name: 'Work', default: false },
      ],
    })
    show('c1')
    fireEvent.click(screen.getByRole('button', { name: 'Copy' }))
    await waitFor(() => expect(copied).toHaveBeenCalledTimes(1))
    cleanup()
    const copy = copied.mock.calls[0][0] as ContactCopy
    show(undefined, undefined, { ...copy, book: 'b2' })
    fireEvent.click(screen.getByRole('button', { name: 'Create' }))
    await waitFor(() => expect(closed).toHaveBeenCalledTimes(1))
    const request = mutations.create.mutateAsync.mock.calls[0][0] as {
      book: string
    }
    expect(request.book).toBe('b2')
  })

  it('closes a copy without making it', async () => {
    show('c1')
    fireEvent.click(screen.getByRole('button', { name: 'Copy' }))
    await waitFor(() => expect(copied).toHaveBeenCalledTimes(1))
    cleanup()
    show(undefined, undefined, copied.mock.calls[0][0] as ContactCopy)
    fireEvent.click(screen.getByRole('button', { name: 'Close' }))
    expect(closed).toHaveBeenCalledTimes(1)
    expect(mutations.create.mutateAsync).not.toHaveBeenCalled()
  })
})

describe('ContactPanel merging', () => {
  // The opened card is plain; the one picked is linked to a Mochi person, so
  // it survives and the opened one is absorbed into it.
  const linked = {
    ...contact,
    id: 'c2',
    person: 'p1',
    name: 'Ada Byron',
    etag: 'e7',
  }

  function merge() {
    queries.contacts = [contact, linked]
    mutations.preview.mutateAsync = vi
      .fn()
      .mockResolvedValue({ contact: linked, source: contact })
    show('c1')
    fireEvent.click(screen.getByRole('button', { name: 'Merge' }))
  }

  it('offers every other contact, not the one open', async () => {
    merge()
    const list = await screen.findByRole('dialog', { name: 'Merge contacts' })
    expect(list).toHaveTextContent('Ada Byron')
    expect(
      [...list.querySelectorAll('li')].map((item) => item.textContent)
    ).toEqual(['Ada Byron'])
  })

  it('merges the contact picked at once, letting the server combine the cards, and follows the survivor', async () => {
    merge()
    fireEvent.click(await screen.findByRole('button', { name: 'Ada Byron' }))
    await waitFor(() => expect(opened).toHaveBeenCalledWith('c2'))
    expect(mutations.preview.mutateAsync).toHaveBeenCalledWith({
      contact: 'c1',
      source: 'c2',
    })
    expect(updates()).toEqual([
      { contact: 'c2', etag: 'e7', source: { id: 'c1', etag: 'e1' } },
    ])
  })

  it('stays on the contact and says why when the merge is refused', async () => {
    merge()
    mutations.preview.mutateAsync = vi
      .fn()
      .mockRejectedValue(new Error('Both contacts are linked'))
    fireEvent.click(await screen.findByRole('button', { name: 'Ada Byron' }))
    await waitFor(() => expect(failures).toHaveLength(1))
    expect(opened).not.toHaveBeenCalled()
    expect(updates()).toHaveLength(0)
  })
})
