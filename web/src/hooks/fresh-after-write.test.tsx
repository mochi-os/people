// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
// The route loaders' answers count as fresh for a few seconds (LOADED_FRESH),
// so a page opened again in that time takes them rather than asking again.
// A write must still show at once: here a list is read, its page closes, a
// write is made elsewhere, and the page opened again within those seconds
// shows what the write left, not the answer from before it.
import type { ReactNode } from 'react'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { act, renderHook, waitFor } from '@testing-library/react'
import { beforeEach, describe, expect, it, vi } from 'vitest'

const server = vi.hoisted(() => ({
  contacts: [] as { id: string; name: string; book: string }[],
  groups: [] as { id: string; name: string }[],
  profile: '',
}))

vi.mock('@/api/contacts', () => ({
  contactsApi: {
    list: vi.fn(async () => ({
      contacts: server.contacts.map((contact) => ({ ...contact })),
      received: [],
      sent: [],
    })),
    listBooks: vi.fn(async () => ({ books: [] })),
    photos: vi.fn(async () => ({ changed: 0 })),
    create: vi.fn(async ({ name }: { name: string }) => {
      const contact = { id: 'c' + (server.contacts.length + 1), name, book: '' }
      server.contacts.push(contact)
      return { contact }
    }),
    update: vi.fn(
      async ({ contact, name }: { contact: string; name: string }) => {
        const found = server.contacts.find((c) => c.id === contact)!
        found.name = name
        return { contact: { ...found } }
      }
    ),
    delete: vi.fn(async (contact: string) => {
      server.contacts = server.contacts.filter((c) => c.id !== contact)
      return {}
    }),
  },
}))

vi.mock('@/api/groups', () => ({
  groupsApi: {
    list: vi.fn(async () => server.groups.map((group) => ({ ...group }))),
    get: vi.fn(),
    create: vi.fn(async ({ name }: { name: string }) => {
      server.groups.push({ id: 'g' + (server.groups.length + 1), name })
      return {}
    }),
    update: vi.fn(async ({ id, name }: { id: string; name: string }) => {
      server.groups.find((g) => g.id === id)!.name = name
      return {}
    }),
    delete: vi.fn(async (id: string) => {
      server.groups = server.groups.filter((g) => g.id !== id)
      return {}
    }),
  },
}))

vi.mock('@/api/person', () => ({
  personApi: {
    getInformation: vi.fn(async () => ({
      name: 'Me',
      profile: server.profile,
    })),
    setProfile: vi.fn(async (_person: string, profile: string) => {
      server.profile = profile
      return {}
    }),
  },
}))

const {
  useContactsQuery,
  useCreateContactMutation,
  useDeleteContactMutation,
  useUpdateContactMutation,
} = await import('./useContacts')
const {
  useCreateGroupMutation,
  useDeleteGroupMutation,
  useGroupsQuery,
  useUpdateGroupMutation,
} = await import('./useGroups')
const { usePersonInformationQuery, useSetProfileMutation } =
  await import('./usePerson')
const { contactsQuery, groupsQuery, personInformationQuery } =
  await import('@/lib/queries')

beforeEach(() => {
  server.contacts = [{ id: 'c1', name: 'Ann', book: '' }]
  server.groups = [{ id: 'g1', name: 'Family' }]
  server.profile = 'Before'
})

// As the app's own client: nothing is fresh unless its query says so.
function client() {
  return new QueryClient({
    defaultOptions: { queries: { retry: false, staleTime: 0 } },
  })
}

function wrap(queryClient: QueryClient) {
  return ({ children }: { children: ReactNode }) => (
    <QueryClientProvider client={queryClient}>{children}</QueryClientProvider>
  )
}

// Read the list as its route's loader does, open its page and close it again,
// make the write from another component, then open the page again at once,
// well inside LOADED_FRESH.
async function reopenedAfter<T, W>(
  queryClient: QueryClient,
  prefetch: () => Promise<unknown>,
  usePage: () => T,
  useWrite: () => { mutateAsync: (variables: W) => Promise<unknown> },
  variables: W
) {
  await prefetch()
  const first = renderHook(usePage, { wrapper: wrap(queryClient) })
  first.unmount()
  const write = renderHook(useWrite, { wrapper: wrap(queryClient) })
  await act(() => write.result.current.mutateAsync(variables))
  write.unmount()
  return renderHook(usePage, { wrapper: wrap(queryClient) })
}

const names = (list: { name: string }[] | undefined) =>
  list?.map((item) => item.name)

describe('a page opened again just after a write', () => {
  it('shows a contact made', async () => {
    const queryClient = client()
    const page = await reopenedAfter(
      queryClient,
      () => queryClient.prefetchQuery(contactsQuery()),
      () => useContactsQuery(),
      () => useCreateContactMutation(),
      { name: 'Bob' } as never
    )
    await waitFor(() =>
      expect(names(page.result.current.contacts)).toEqual(['Ann', 'Bob'])
    )
  })

  it('shows a contact edited', async () => {
    const queryClient = client()
    const page = await reopenedAfter(
      queryClient,
      () => queryClient.prefetchQuery(contactsQuery()),
      () => useContactsQuery(),
      () => useUpdateContactMutation(),
      { contact: 'c1', name: 'Anne' } as never
    )
    await waitFor(() =>
      expect(names(page.result.current.contacts)).toEqual(['Anne'])
    )
  })

  it('leaves out a contact deleted', async () => {
    const queryClient = client()
    const page = await reopenedAfter(
      queryClient,
      () => queryClient.prefetchQuery(contactsQuery()),
      () => useContactsQuery(),
      () => useDeleteContactMutation(),
      { contact: 'c1' }
    )
    await waitFor(() => expect(page.result.current.contacts).toEqual([]))
  })

  it('shows a group made, renamed and deleted', async () => {
    const queryClient = client()
    const made = await reopenedAfter(
      queryClient,
      () => queryClient.prefetchQuery(groupsQuery()),
      () => useGroupsQuery(),
      () => useCreateGroupMutation(),
      { name: 'Work' } as never
    )
    await waitFor(() =>
      expect(names(made.result.current.data)).toEqual(['Family', 'Work'])
    )
    made.unmount()

    const renamed = await reopenedAfter(
      queryClient,
      async () => {},
      () => useGroupsQuery(),
      () => useUpdateGroupMutation(),
      { id: 'g1', name: 'Kin' } as never
    )
    await waitFor(() =>
      expect(names(renamed.result.current.data)).toEqual(['Kin', 'Work'])
    )
    renamed.unmount()

    const deleted = await reopenedAfter(
      queryClient,
      async () => {},
      () => useGroupsQuery(),
      () => useDeleteGroupMutation(),
      { id: 'g1' } as never
    )
    await waitFor(() =>
      expect(names(deleted.result.current.data)).toEqual(['Work'])
    )
  })

  it('shows a profile edited', async () => {
    const queryClient = client()
    const page = await reopenedAfter(
      queryClient,
      () => queryClient.prefetchQuery(personInformationQuery('me')),
      () => usePersonInformationQuery('me'),
      () => useSetProfileMutation('me'),
      'After'
    )
    await waitFor(() => expect(page.result.current.data?.profile).toBe('After'))
  })
})

// The other side of the same rule: with no write, the page opened again in
// those seconds takes the answer it has rather than asking again.
it('asks nothing again for a page opened again with no write', async () => {
  const { contactsApi } = await import('@/api/contacts')
  const queryClient = client()
  await queryClient.prefetchQuery(contactsQuery())
  const asked = vi.mocked(contactsApi.list).mock.calls.length
  renderHook(() => useContactsQuery(), { wrapper: wrap(queryClient) }).unmount()
  const again = renderHook(() => useContactsQuery(), {
    wrapper: wrap(queryClient),
  })
  await waitFor(() =>
    expect(names(again.result.current.contacts)).toEqual(['Ann'])
  )
  expect(vi.mocked(contactsApi.list).mock.calls.length).toBe(asked)
})
