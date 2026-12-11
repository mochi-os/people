// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { i18n } from '@lingui/core'
import { I18nProvider } from '@lingui/react'
import type { NavItem, NavMenuItem, SidebarData } from '@mochi/web'
import { fireEvent, render, screen, waitFor } from '@testing-library/react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { PeopleLayout } from './people-layout'

const book = (id: string, name: string) => ({
  id,
  fingerprint: id,
  name,
  count: 0,
  default: false,
  version: 0,
  created: 0,
  updated: 0,
})

const state = vi.hoisted(() => ({
  viewing: '',
  navigate: vi.fn(),
  remove: vi.fn(),
  avatar: '',
  received: [] as unknown[],
  // Whether the page is on a domain route at all, entity or app.
  routed: false,
  // The entity a domain route names; null off one and on an app route.
  entity: null as { id: string; fingerprint: string } | null,
  // The route the address matched, and the person its path names.
  page: '/_authenticated/',
  person: '',
  // The signed-in user's queries the layout asked for, by name.
  asked: [] as string[],
  // Whether a user is signed in: an anonymous visitor has no token and no
  // identity.
  signedIn: true,
}))

const routed = { id: 'routed-entity-id', fingerprint: 'routedfp' }

beforeEach(() => {
  state.navigate = vi.fn()
  state.remove = vi.fn().mockResolvedValue({})
  state.avatar = ''
  state.received = []
  state.routed = false
  state.entity = null
  state.page = '/_authenticated/'
  state.person = ''
  state.asked = []
  state.signedIn = true
})

// A query the layout made, counted only when it is enabled.
function ask(name: string, options?: { enabled?: boolean }) {
  if (options?.enabled !== false) state.asked.push(name)
}

// A host routed to a person: every domain route names its entity.
function entityRoute() {
  state.routed = true
  state.entity = routed
}

// The sidebar reduced to what a test reads: the book menus, so it can pick
// Delete from one, the profile entry's icon and the badges.
vi.mock('@mochi/web', async (original) => ({
  ...(await original<typeof import('@mochi/web')>()),
  useAuthStore: (
    select: (store: { identity: string; token: string }) => unknown
  ) =>
    select(
      state.signedIn
        ? { identity: 'me', token: 'token' }
        : { identity: '', token: '' }
    ),
  // A formatter that shows it was used, whatever the test's locale.
  useFormat: () => ({ formatNumber: (value: number) => `#${value}` }),
  isDomainEntityRouting: () => state.routed,
  getDomainEntity: () => state.entity,
  NotFoundError: () => <div data-testid='not-found' />,
  AuthenticatedLayout: ({ sidebarData }: { sidebarData?: SidebarData }) =>
    !sidebarData ? (
      <div data-testid='no-sidebar' />
    ) : (
      <div data-testid='sidebar'>
        {sidebarData.navGroups.flatMap((group) =>
          (group.items as NavItem[]).flatMap((item) => {
            const Icon = item.icon as React.FC | undefined
            const badge = (item as { badge?: string }).badge
            return [
              item.title === 'Profile' && Icon ? (
                <span key={`${item.title}-icon`} data-testid='profile-icon'>
                  <Icon />
                </span>
              ) : null,
              badge ? (
                <span key={`${item.title}-badge`} data-testid='badge'>
                  {badge}
                </span>
              ) : null,
              ...((item as { menu?: NavMenuItem[] }).menu ?? []).map(
                (entry) => (
                  <button
                    key={`${item.title}-${entry.title}`}
                    onClick={entry.onClick}
                  >{`${entry.title} ${item.title}`}</button>
                )
              ),
            ]
          })
        )}
      </div>
    ),
}))
vi.mock('@/hooks/usePerson', () => ({
  // Enabled by its argument, as the hook is.
  usePersonInformationQuery: (person: string) => {
    ask('information', { enabled: Boolean(person) })
    return { data: { avatar: state.avatar } }
  },
}))
vi.mock('@tanstack/react-router', () => ({
  useNavigate: () => state.navigate,
  useMatches: ({
    select,
  }: {
    select: (
      matches: { routeId: string; params: Record<string, string> }[]
    ) => unknown
  }) =>
    select([
      { routeId: '__root__', params: {} },
      {
        routeId: state.page,
        params: state.person ? { personId: state.person } : {},
      },
    ]),
  useMatchRoute:
    () =>
    ({ params }: { params: { id: string } }) =>
      params.id === state.viewing ? params : false,
}))
vi.mock('@/hooks/useContacts', () => ({
  useBooksQuery: (options?: { enabled?: boolean }) => {
    ask('books', options)
    return { data: { books: [book('b1', 'Family'), book('b2', 'Work')] } }
  },
  useContactsQuery: (_book?: string, options?: { enabled?: boolean }) => {
    ask('contacts', options)
    return { data: { contacts: [], received: state.received, sent: [] } }
  },
  useCreateBookMutation: () => ({ mutateAsync: vi.fn(), isPending: false }),
  useDeleteBookMutation: () => ({
    mutateAsync: state.remove,
    isPending: false,
  }),
  useRenameBookMutation: () => ({ mutateAsync: vi.fn(), isPending: false }),
}))
vi.mock('@/hooks/useGroups', () => ({
  useGroupsQuery: (options?: { enabled?: boolean }) => {
    ask('groups', options)
    return { data: [], isLoading: false }
  },
}))
vi.mock('@/features/contacts/connect-dialog', () => ({
  ConnectDialog: () => null,
}))
vi.mock('@/features/groups/group-dialog', () => ({ GroupDialog: () => null }))

function show() {
  render(
    <QueryClientProvider client={new QueryClient()}>
      <I18nProvider i18n={i18n}>
        <PeopleLayout />
      </I18nProvider>
    </QueryClientProvider>
  )
}

function remove(name: string) {
  show()
  fireEvent.click(screen.getByRole('button', { name: `Delete ${name}` }))
  fireEvent.click(screen.getByRole('button', { name: /^Delete$/ }))
}

describe('PeopleLayout', () => {
  it('leaves the page of an address book once it is deleted', async () => {
    state.viewing = 'b2'
    remove('Work')
    await waitFor(() => expect(state.remove).toHaveBeenCalledWith('b2'))
    await waitFor(() =>
      expect(state.navigate).toHaveBeenCalledWith({ to: '/' })
    )
  })

  it('stays where it is when another address book is deleted', async () => {
    state.viewing = 'b1'
    remove('Work')
    await waitFor(() => expect(state.remove).toHaveBeenCalledWith('b2'))
    await new Promise((resolve) => setTimeout(resolve, 50))
    expect(state.navigate).not.toHaveBeenCalled()
  })

  it("versions the user's own avatar by its stamp, so an upload shows at once", () => {
    state.avatar = '1790000000'
    show()
    const image = screen.getByTestId('profile-icon').querySelector('img')
    expect(image?.getAttribute('src')).toContain('/me/-/avatar?v=1790000000')
  })

  it('counts pending invitations through the number formatter', () => {
    state.received = [{ id: 'p1' }, { id: 'p2' }]
    show()
    expect(screen.getByTestId('badge')).toHaveTextContent('#2')
  })

  it("asks for the signed-in user's contacts, books, groups and profile off a domain route", () => {
    show()
    expect(new Set(state.asked)).toEqual(
      new Set(['contacts', 'books', 'groups', 'information'])
    )
  })

  // THE POINT: a person's public page is drawn in this layout for anyone, and
  // the signed-in user's queries would each be refused for an anonymous one.
  it('asks for none of them for an anonymous visitor on the app path', () => {
    state.signedIn = false
    state.page = '/_authenticated/$personId'
    state.person = 'someone'
    show()
    expect(state.asked).toEqual([])
  })

  // THE POINT: a host routed to a person answers none of the signed-in user's
  // class actions ("No action answers /people/-/contacts" on acunningham.org).
  it('asks for none of them on a host routed to a person, and shows no sidebar', () => {
    entityRoute()
    show()
    expect(state.asked).toEqual([])
    expect(screen.getByTestId('no-sidebar')).toBeInTheDocument()
    expect(screen.queryByTestId('sidebar')).toBeNull()
  })

  // A host routed to the People app answers class actions as the app's own
  // path does, so it has the whole app.
  it('shows the whole app on a host routed to the People app', () => {
    state.routed = true
    show()
    expect(screen.getByTestId('sidebar')).toBeInTheDocument()
    expect(screen.queryByTestId('not-found')).toBeNull()
    expect(new Set(state.asked)).toEqual(
      new Set(['contacts', 'books', 'groups', 'information'])
    )
  })

  it.each([
    ['id', routed.id],
    ['fingerprint', routed.fingerprint],
  ])(
    "shows the routed person's page by its %s on a host routed to a person",
    (_, person) => {
      entityRoute()
      state.page = '/_authenticated/$personId'
      state.person = person
      show()
      expect(screen.getByTestId('no-sidebar')).toBeInTheDocument()
      expect(screen.queryByTestId('not-found')).toBeNull()
    }
  )

  // Core answers every person action there for the routed person, so another
  // person's address would show the routed one under the other's name.
  it("answers another person's page as not found on a host routed to a person", () => {
    entityRoute()
    state.page = '/_authenticated/$personId'
    state.person = 'someone-else'
    show()
    expect(screen.getByTestId('not-found')).toBeInTheDocument()
    expect(screen.queryByTestId('no-sidebar')).toBeNull()
    expect(screen.queryByTestId('sidebar')).toBeNull()
  })

  // The signed-in user's own pages reach the SPA on a routed host through
  // :person (/profile, /invitations) and books/:id; each asks class actions.
  // Neither layout mounts: not the sidebar layout that asks for them, nor the
  // bare one that would frame the page.
  it.each([
    '/_authenticated/profile',
    '/_authenticated/invitations',
    '/_authenticated/books/$id',
    '/_authenticated/contacts/$id',
    '/_authenticated/contacts/new',
    '/_authenticated/groups/$id',
  ])('answers %s as not found on a host routed to a person', (page) => {
    entityRoute()
    state.page = page
    show()
    expect(screen.getByTestId('not-found')).toBeInTheDocument()
    expect(screen.queryByTestId('no-sidebar')).toBeNull()
    expect(screen.queryByTestId('sidebar')).toBeNull()
  })
})
