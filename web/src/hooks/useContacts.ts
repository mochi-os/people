// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
import {
  queryOptions,
  useMutation,
  useQuery,
  useQueryClient,
  type UseMutationOptions,
  type UseQueryOptions,
} from '@tanstack/react-query'
import { useQueryWithError } from '@mochi/web'
import {
  contactsApi,
  type CreateContactRequest,
  type GetBooksResponse,
  type GetContactResponse,
  type GetContactsResponse,
  type InvitePolicy,
  type MutationSuccessResponse,
  type PreferencesResponse,
  type SearchDirectoryResponse,
  type SearchLocalUsersResponse,
  type SearchNetworksResponse,
  type Standing,
  type UpdateContactRequest,
} from '@/api/contacts'
import { LOADED_FRESH } from '@/lib/fresh'

const contactKeys = {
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

// Every write can move a contact between books, change a book's count or end a
// friendship, so both lists are refetched after any of them.
const useInvalidateContacts = () => {
  const queryClient = useQueryClient()
  return () => {
    queryClient.invalidateQueries({ queryKey: contactKeys.all() })
    queryClient.invalidateQueries({ queryKey: contactKeys.books() })
  }
}

// The friends' photos, asked for after each list fetch rather than inside it,
// so an offline friend's server never holds the list up. Keyed on when the
// list arrived, so every listing asks once however many screens share it - a
// refetch on focus, so a tab left open still gets the daily refresh, and the
// one after a write such as accepting a friend, whose photo is due at once -
// as the listing itself did before. The key sits outside contactKeys.all(),
// and the list is reloaded only when a photo changed.
const useContactPhotos = (listed: number) => {
  const queryClient = useQueryClient()
  useQuery({
    queryKey: ['contact-photos', listed],
    queryFn: async () => {
      const { changed } = await contactsApi.photos()
      if (changed > 0) {
        void queryClient.invalidateQueries({ queryKey: contactKeys.all() })
      }
      return changed
    },
    enabled: listed > 0,
    staleTime: Infinity,
    retry: false,
  })
}

// Shared by the hook and the layout's loader, which starts it.
export function contactsQuery() {
  return queryOptions<GetContactsResponse, Error>({
    // The book is not part of the key: one query serves every book view, so
    // the invitations badge and the book pages share a single request.
    queryKey: contactKeys.all(),
    queryFn: () => contactsApi.list(),
    staleTime: LOADED_FRESH,
  })
}

export const useContactsQuery = (book?: string) => {
  const { data, dataUpdatedAt, isLoading, isError, error, refetch } =
    useQueryWithError(contactsQuery())
  useContactPhotos(dataUpdatedAt)

  const contacts = book
    ? (data?.contacts ?? []).filter((contact) => contact.book === book)
    : data?.contacts

  return {
    data,
    contacts,
    isLoading,
    isError,
    error,
    refetch,
  }
}

export const useContactQuery = (
  contact: string,
  options?: Omit<UseQueryOptions<GetContactResponse>, 'queryKey' | 'queryFn'>
) =>
  useQuery<GetContactResponse>({
    queryKey: contactKeys.one(contact),
    queryFn: () => contactsApi.get(contact),
    ...options,
  })

// Where the user stands with one person, read for that person alone.
export const useStandingQuery = (person: string) =>
  useQuery<Standing>({
    queryKey: contactKeys.standing(person),
    queryFn: () => contactsApi.standing(person),
    enabled: Boolean(person),
  })

// The merge of two contacts as it would be saved, read without writing.
export const useMergePreviewMutation = () =>
  useMutation({
    mutationFn: ({ contact, source }: { contact: string; source: string }) =>
      contactsApi.get(contact, source),
  })

// Shared by the hook and the layout's loader, which starts it.
export function booksQuery() {
  return queryOptions<GetBooksResponse>({
    queryKey: contactKeys.books(),
    queryFn: () => contactsApi.listBooks(),
    staleTime: LOADED_FRESH,
  })
}

export const useBooksQuery = () => useQuery(booksQuery())

export const useSearchDirectoryQuery = (
  query: string,
  options?: Omit<
    UseQueryOptions<SearchDirectoryResponse>,
    'queryKey' | 'queryFn'
  >
) =>
  useQuery<SearchDirectoryResponse>({
    queryKey: contactKeys.search(query),
    queryFn: () => contactsApi.search(query),
    ...options,
  })

export const useSearchNetworksQuery = (
  query: string,
  options?: Omit<
    UseQueryOptions<SearchNetworksResponse>,
    'queryKey' | 'queryFn'
  >
) =>
  useQuery<SearchNetworksResponse>({
    queryKey: contactKeys.networks(query),
    queryFn: () => contactsApi.networks(query),
    ...options,
  })

export const useSearchLocalUsersQuery = (
  query: string,
  options?: Omit<
    UseQueryOptions<SearchLocalUsersResponse>,
    'queryKey' | 'queryFn'
  >
) =>
  useQuery<SearchLocalUsersResponse>({
    queryKey: contactKeys.localUsers(query),
    queryFn: () => contactsApi.searchLocalUsers(query),
    ...options,
  })

export const useCreateContactMutation = (
  options?: UseMutationOptions<
    GetContactResponse,
    unknown,
    CreateContactRequest,
    unknown
  >
) => {
  const queryClient = useQueryClient()
  const invalidate = useInvalidateContacts()
  const { onSuccess, ...rest } = options ?? {}
  return useMutation({
    mutationFn: (payload: CreateContactRequest) => contactsApi.create(payload),
    onSuccess: (data, variables, context, mutation) => {
      invalidate()
      // The contact as made, so the panel that opens on it shows it at once.
      queryClient.setQueryData<GetContactResponse>(
        contactKeys.one(data.contact.id),
        { contact: data.contact }
      )
      onSuccess?.(data, variables, context, mutation)
    },
    ...rest,
  })
}

export const useUpdateContactMutation = (
  options?: UseMutationOptions<
    GetContactResponse,
    unknown,
    UpdateContactRequest,
    unknown
  >
) => {
  const queryClient = useQueryClient()
  const invalidate = useInvalidateContacts()
  const { onSuccess, ...rest } = options ?? {}
  return useMutation({
    mutationFn: (payload: UpdateContactRequest) => contactsApi.update(payload),
    onSuccess: (data, variables, context, mutation) => {
      invalidate()
      // The contact as saved, so the editor next opened on it starts from
      // this card rather than the one kept from before the save.
      queryClient.setQueryData<GetContactResponse>(
        contactKeys.one(data.contact.id),
        { contact: data.contact }
      )
      queryClient.invalidateQueries({
        queryKey: contactKeys.one(variables.contact),
      })
      // A merge writes to whichever contact survives and deletes the other.
      if (variables.source) {
        queryClient.invalidateQueries({
          queryKey: contactKeys.one(data.contact.id),
        })
        queryClient.removeQueries({
          queryKey: contactKeys.one(variables.source.id),
        })
      }
      onSuccess?.(data, variables, context, mutation)
    },
    ...rest,
  })
}

interface ContactMutationVariables {
  contact: string
}

export const useDeleteContactMutation = (
  options?: UseMutationOptions<
    MutationSuccessResponse,
    unknown,
    ContactMutationVariables,
    unknown
  >
) => {
  const invalidate = useInvalidateContacts()
  const { onSuccess, ...rest } = options ?? {}
  return useMutation({
    mutationFn: ({ contact }: ContactMutationVariables) =>
      contactsApi.delete(contact),
    onSuccess: (data, variables, context, mutation) => {
      invalidate()
      onSuccess?.(data, variables, context, mutation)
    },
    ...rest,
  })
}

export const useCreateBookMutation = () => {
  const invalidate = useInvalidateContacts()
  return useMutation({
    mutationFn: (name: string) => contactsApi.createBook(name),
    onSuccess: invalidate,
  })
}

export const useRenameBookMutation = () => {
  const invalidate = useInvalidateContacts()
  return useMutation({
    mutationFn: (payload: { book: string; name: string }) =>
      contactsApi.renameBook(payload),
    onSuccess: invalidate,
  })
}

export const useDeleteBookMutation = () => {
  const invalidate = useInvalidateContacts()
  return useMutation({
    mutationFn: (book: string) => contactsApi.deleteBook(book),
    onSuccess: invalidate,
  })
}

interface PersonMutationVariables {
  person: string
}

// Ending a friendship or an invitation; on XMPP, through one account alone
// where one is named.
interface RemoveMutationVariables extends PersonMutationVariables {
  account?: string
}

export const useInviteFriendMutation = (
  options?: UseMutationOptions<
    MutationSuccessResponse,
    unknown,
    {
      person: string
      name: string
      contact?: string
      book?: string
      account?: string
    },
    unknown
  >
) => {
  const invalidate = useInvalidateContacts()
  const { onSuccess, ...rest } = options ?? {}
  return useMutation({
    mutationFn: (payload: {
      person: string
      name: string
      contact?: string
      book?: string
      account?: string
    }) => contactsApi.invite(payload),
    onSuccess: (data, variables, context, mutation) => {
      invalidate()
      onSuccess?.(data, variables, context, mutation)
    },
    ...rest,
  })
}

export const useAcceptFriendMutation = (
  options?: UseMutationOptions<
    MutationSuccessResponse,
    unknown,
    PersonMutationVariables,
    unknown
  >
) => {
  const invalidate = useInvalidateContacts()
  const { onSuccess, ...rest } = options ?? {}
  return useMutation({
    mutationFn: ({ person }: PersonMutationVariables) =>
      contactsApi.accept(person),
    onSuccess: (data, variables, context, mutation) => {
      invalidate()
      onSuccess?.(data, variables, context, mutation)
    },
    ...rest,
  })
}

export const useIgnoreFriendMutation = (
  options?: UseMutationOptions<
    MutationSuccessResponse,
    unknown,
    PersonMutationVariables,
    unknown
  >
) => {
  const invalidate = useInvalidateContacts()
  const { onSuccess, ...rest } = options ?? {}
  return useMutation({
    mutationFn: ({ person }: PersonMutationVariables) =>
      contactsApi.ignore(person),
    onSuccess: (data, variables, context, mutation) => {
      invalidate()
      onSuccess?.(data, variables, context, mutation)
    },
    ...rest,
  })
}

// Ends a friendship, and cancels a sent invitation; the contact stays.
export const useRemoveFriendMutation = (
  options?: UseMutationOptions<
    MutationSuccessResponse,
    unknown,
    RemoveMutationVariables,
    unknown
  >
) => {
  const invalidate = useInvalidateContacts()
  const { onSuccess, ...rest } = options ?? {}
  return useMutation({
    mutationFn: ({ person, account }: RemoveMutationVariables) =>
      contactsApi.removeFriend(person, account),
    onSuccess: (data, variables, context, mutation) => {
      invalidate()
      onSuccess?.(data, variables, context, mutation)
    },
    ...rest,
  })
}

export const usePreferencesQuery = () =>
  useQuery<PreferencesResponse>({
    queryKey: contactKeys.preferences(),
    queryFn: () => contactsApi.getPreferences(),
  })

export const useSetPreferencesMutation = () => {
  const queryClient = useQueryClient()
  return useMutation({
    mutationFn: (policy: InvitePolicy) =>
      contactsApi.setPreferences({ policy }),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: contactKeys.preferences() })
    },
  })
}
