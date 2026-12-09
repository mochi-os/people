// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
// Each route's loader asks for its page's data beside the route's code, rather
// than once the page has mounted. The loaders and the hooks share their
// options, so a page mounting on the loader's answer asks for nothing a second
// time. Each case holds every answer back, so a request seen at all was sent
// before any answer arrived; then it lets them through, mounts the page's own
// hooks, and counts again.
import type { ReactNode } from 'react'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { useAuthStore } from '@mochi/web'
import { renderHook } from '@testing-library/react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { useBooksQuery, useContactsQuery } from '@/hooks/useContacts'
import { useGroupQuery, useGroupsQuery } from '@/hooks/useGroups'
import { usePersonInformationQuery } from '@/hooks/usePerson'
import { Route as person } from './$personId'
import { Route as group } from './groups/$id'
import { Route as index } from './index'
import { Route as layout } from './route'

const state = vi.hoisted(() => ({
  entity: null as { id: string; fingerprint: string } | null,
  asked: [] as string[],
  held: [] as (() => void)[],
  holding: true,
}))

// Records a request and holds its answer until release().
function ask(name: string, answer: unknown) {
  state.asked.push(name)
  return new Promise((resolve) => {
    if (state.holding) state.held.push(() => resolve(answer))
    else resolve(answer)
  })
}

vi.mock('@mochi/web', async (original) => ({
  ...(await original<typeof import('@mochi/web')>()),
  getDomainEntity: () => state.entity,
}))

vi.mock('@/api/contacts', async (original) => {
  const real = await original<typeof import('@/api/contacts')>()
  return {
    ...real,
    contactsApi: {
      ...real.contactsApi,
      list: () => ask('contacts', { contacts: [] }),
      listBooks: () => ask('books', { books: [] }),
      // Asked after each listing, as before the loaders; not counted here.
      photos: () => Promise.resolve({ changed: 0 }),
    },
  }
})

vi.mock('@/api/groups', async (original) => {
  const real = await original<typeof import('@/api/groups')>()
  return {
    ...real,
    groupsApi: {
      ...real.groupsApi,
      list: () => ask('groups', []),
      get: (id: string) => ask(`group ${id}`, { group: { id }, members: [] }),
    },
  }
})

vi.mock('@/api/person', async (original) => {
  const real = await original<typeof import('@/api/person')>()
  return {
    ...real,
    personApi: {
      ...real.personApi,
      getInformation: (who: string) => ask(`person ${who}`, { name: who }),
    },
  }
})

beforeEach(() => {
  state.entity = null
  state.asked = []
  state.held = []
  state.holding = true
  useAuthStore.setState({ isInitialized: true, identity: 'me' })
})

// As the app's own client: nothing is fresh unless its query says so.
function client() {
  return new QueryClient({
    defaultOptions: { queries: { retry: false, staleTime: 0 } },
  })
}

// Call a route's loader as the router does, with what each reads.
function load(
  route: { options: object },
  queryClient: QueryClient,
  params: Record<string, string> = {}
) {
  const { loader } = route.options as { loader: (match: object) => unknown }
  return loader({ context: { queryClient }, params })
}

function release() {
  state.holding = false
  for (const answer of state.held) answer()
  state.held = []
}

async function settled(queryClient: QueryClient) {
  await vi.waitFor(() =>
    expect(
      queryClient
        .getQueryCache()
        .getAll()
        .every((query) => query.state.status === 'success')
    ).toBe(true)
  )
}

// Mount the page's own hooks on the loader's answers, and give any request
// they would send the time to go.
async function mount(queryClient: QueryClient, usePage: () => unknown) {
  const wrapper = ({ children }: { children: ReactNode }) => (
    <QueryClientProvider client={queryClient}>{children}</QueryClientProvider>
  )
  renderHook(usePage, { wrapper })
  await new Promise((resolve) => setTimeout(resolve, 20))
}

describe('people route loaders', () => {
  it("the layout's asks for the sidebar's data before the layout mounts", async () => {
    const queryClient = client()
    load(layout, queryClient)
    const requests = ['books', 'contacts', 'groups', 'person me']
    expect([...state.asked].sort()).toEqual(requests)
    expect(state.held).toHaveLength(requests.length)

    release()
    await settled(queryClient)
    await mount(queryClient, () => {
      useContactsQuery()
      useBooksQuery()
      useGroupsQuery()
      usePersonInformationQuery('me')
    })
    expect([...state.asked].sort()).toEqual(requests)
  })

  it("the layout's asks for nothing on a host routed to a person", () => {
    state.entity = { id: 'entity', fingerprint: 'abcdefghi' }
    load(layout, client())
    expect(state.asked).toEqual([])
  })

  it("the layout's asks for nothing when nobody is signed in", () => {
    useAuthStore.setState({ token: '', identity: '' })
    load(layout, client())
    expect(state.asked).toEqual([])
  })

  it("a person's page asks for that person", async () => {
    const queryClient = client()
    load(person, queryClient, { personId: 'abcdefghi' })
    expect(state.asked).toEqual(['person abcdefghi'])

    release()
    await settled(queryClient)
    await mount(queryClient, () => usePersonInformationQuery('abcdefghi'))
    expect(state.asked).toEqual(['person abcdefghi'])
  })

  it('the index asks for the routed person on a host routed to one', async () => {
    state.entity = { id: 'entity', fingerprint: 'abcdefghi' }
    const queryClient = client()
    load(index, queryClient)
    expect(state.asked).toEqual(['person abcdefghi'])

    release()
    await settled(queryClient)
    await mount(queryClient, () => usePersonInformationQuery('abcdefghi'))
    expect(state.asked).toEqual(['person abcdefghi'])
  })

  it("the index leaves the contacts to the layout on the app's own path", () => {
    load(index, client())
    expect(state.asked).toEqual([])
  })

  it("a group's page asks for the group", async () => {
    const queryClient = client()
    load(group, queryClient, { id: 'g1' })
    expect(state.asked).toEqual(['group g1'])

    release()
    await settled(queryClient)
    await mount(queryClient, () => useGroupQuery('g1'))
    expect(state.asked).toEqual(['group g1'])
  })
})
