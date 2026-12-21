// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
// The queries the route loaders start, with the keys the hooks' writes
// refetch by. The loaders sit in the app's first file, so this file imports
// only the API calls: the hooks, their writes and react-query's hook code
// load with the pages that use them.
import { queryOptions } from '@tanstack/react-query'
import {
  contactsApi,
  type GetBooksResponse,
  type GetContactsResponse,
} from '@/api/contacts'
import { groupsApi, type Group, type GroupMember } from '@/api/groups'
import { personApi } from '@/api/person'

// How long an answer a route's loader asked for counts as fresh, in
// milliseconds. The loader starts a page's queries beside the route's code,
// and the page's hooks, mounting once that code arrives, take the answer
// while it is this fresh rather than ask again. Only that long, so a page
// opened later reads its data afresh, as it did before the loaders. Writes
// refetch whatever they change however fresh it is.
export const LOADED_FRESH = 3_000

export const contactKeys = {
  all: () => ['contacts'] as const,
  one: (contact: string) => ['contacts', contact] as const,
  books: () => ['books'] as const,
  search: (query: string) => ['contacts', 'search', query] as const,
  networks: (query: string) => ['contacts', 'networks', query] as const,
  // Under contacts, so every write that refetches the list refetches it too.
  standing: (person: string) => ['contacts', 'standing', person] as const,
  localUsers: (query: string) => ['users', 'search', query] as const,
  preferences: () => ['people', 'preferences'] as const,
}

export const groupKeys = {
  all: () => ['groups'] as const,
  detail: (id: string) => ['groups', id] as const,
}

export const informationKey = (person: string) =>
  ['person', 'information', person] as const

// Started by the layout's loader.
export function contactsQuery() {
  return queryOptions<GetContactsResponse, Error>({
    // The book is not part of the key: one query serves every book view, so
    // the invitations badge and the book pages share a single request.
    queryKey: contactKeys.all(),
    queryFn: () => contactsApi.list(),
    staleTime: LOADED_FRESH,
  })
}

// Started by the layout's loader.
export function booksQuery() {
  return queryOptions<GetBooksResponse>({
    queryKey: contactKeys.books(),
    queryFn: () => contactsApi.listBooks(),
    staleTime: LOADED_FRESH,
  })
}

// Started by the layout's loader, for the sidebar's groups.
export function groupsQuery() {
  return queryOptions<Group[]>({
    queryKey: groupKeys.all(),
    queryFn: () => groupsApi.list(),
    staleTime: LOADED_FRESH,
  })
}

// Started by a group's page's loader.
export function groupQuery(id: string) {
  return queryOptions<{ group: Group; members: GroupMember[] }>({
    queryKey: groupKeys.detail(id),
    queryFn: () => groupsApi.get(id),
    enabled: !!id,
    staleTime: LOADED_FRESH,
  })
}

// Started by the layout's loader for the user's own (the sidebar and the
// profile page), and by a person's page's loader.
export function personInformationQuery(person: string) {
  return queryOptions({
    queryKey: informationKey(person),
    queryFn: () => personApi.getInformation(person),
    enabled: Boolean(person),
    staleTime: LOADED_FRESH,
  })
}
