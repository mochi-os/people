// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
import { useEffect } from 'react'
import {
  queryOptions,
  useMutation,
  useQuery,
  useQueryClient,
} from '@tanstack/react-query'
import {
  authManager,
  optimistic,
  shellSetAvatar,
  useAuthStore,
  type TransferProgress,
} from '@mochi/web'
import { personApi } from '@/api/person'
import type { PersonInformation } from '@/api/types/person'
import { LOADED_FRESH } from '@/lib/fresh'

const informationKey = (person: string) =>
  ['person', 'information', person] as const

export function useMyIdentity(): string {
  const identity = useAuthStore((s) => s.identity)
  const token = useAuthStore((s) => s.token)
  useEffect(() => {
    if (token && !identity) {
      void authManager.loadIdentity(true)
    }
  }, [token, identity])
  return identity
}

// Shared by the hook and the loaders that start it: the layout's, for the
// user's own (the sidebar and the profile page), and a person's page.
export function personInformationQuery(person: string) {
  return queryOptions({
    queryKey: informationKey(person),
    queryFn: () => personApi.getInformation(person),
    enabled: Boolean(person),
    staleTime: LOADED_FRESH,
  })
}

export function usePersonInformationQuery(person: string) {
  return useQuery(personInformationQuery(person))
}

export function useSetProfileMutation(person: string) {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: (profile: string) => personApi.setProfile(person, profile),
    onSuccess: () => qc.invalidateQueries({ queryKey: informationKey(person) }),
  })
}

export function useSetAccentMutation(person: string) {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: (accent: string) => personApi.setAccent(person, accent),
    onSuccess: () => qc.invalidateQueries({ queryKey: informationKey(person) }),
  })
}

export function useSetNameMutation(person: string) {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: (name: string) => personApi.setName(person, name),
    onSuccess: (_, name) => {
      qc.setQueryData<PersonInformation>(informationKey(person), (old) =>
        old ? { ...old, name } : old
      )
    },
  })
}

// The switch flips on the click and goes back if the server refuses; the
// caller says so.
export function useSetPrivacyMutation(person: string) {
  const qc = useQueryClient()
  const patch = optimistic(qc, (privacy: string) => [
    {
      filters: { queryKey: informationKey(person), exact: true },
      update: (old: PersonInformation) => ({ ...old, privacy }),
    },
  ])
  return useMutation({
    mutationFn: (privacy: string) => personApi.setPrivacy(person, privacy),
    onMutate: patch.onMutate,
    onError: (_error, _privacy, context) => patch.rollback(context),
    onSuccess: (_, privacy) => {
      qc.setQueryData<PersonInformation>(informationKey(person), (old) =>
        old ? { ...old, privacy } : old
      )
    },
  })
}

export function useUploadImageMutation(
  person: string,
  slot: 'avatar' | 'banner' | 'favicon'
) {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: ({
      file,
      onProgress,
    }: {
      file: File
      onProgress?: (event: TransferProgress) => void
    }) => {
      if (slot === 'avatar')
        return personApi.setAvatar(person, file, onProgress)
      if (slot === 'banner')
        return personApi.setBanner(person, file, onProgress)
      return personApi.setFavicon(person, file, onProgress)
    },
    onSuccess: (result) => {
      qc.invalidateQueries({ queryKey: informationKey(person) })
      // Tell the menus the avatar image changed: the server answers with the
      // new version token, and without it the menu keeps showing the cached
      // image at the unversioned avatar URL for up to five minutes.
      if (slot === 'avatar' && typeof result.id === 'string') {
        shellSetAvatar(person, result.id)
      }
    },
  })
}
