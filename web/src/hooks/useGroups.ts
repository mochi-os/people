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
} from '@tanstack/react-query'
import {
  groupsApi,
  type AddGroupMemberRequest,
  type CreateGroupRequest,
  type Group,
  type GroupMember,
  type MutationSuccessResponse,
  type RemoveGroupMemberRequest,
  type UpdateGroupRequest,
} from '@/api/groups'
import { LOADED_FRESH } from '@/lib/fresh'

const groupKeys = {
  all: () => ['groups'] as const,
  detail: (id: string) => ['groups', id] as const,
}

// Shared by the hooks and the loaders that start them: the layout's, for the
// sidebar's groups, and a group's page.
export function groupsQuery() {
  return queryOptions<Group[]>({
    queryKey: groupKeys.all(),
    queryFn: () => groupsApi.list(),
    staleTime: LOADED_FRESH,
  })
}

export function groupQuery(id: string) {
  return queryOptions<{ group: Group; members: GroupMember[] }>({
    queryKey: groupKeys.detail(id),
    queryFn: () => groupsApi.get(id),
    enabled: !!id,
    staleTime: LOADED_FRESH,
  })
}

export const useGroupsQuery = () => useQuery(groupsQuery())

export const useGroupQuery = (id: string) => useQuery(groupQuery(id))

export const useCreateGroupMutation = (
  options?: UseMutationOptions<
    MutationSuccessResponse,
    unknown,
    CreateGroupRequest,
    unknown
  >
) => {
  const queryClient = useQueryClient()
  const { onSuccess, ...rest } = options ?? {}
  return useMutation({
    mutationFn: (payload: CreateGroupRequest) => groupsApi.create(payload),
    onSuccess: (data, variables, context, mutation) => {
      queryClient.invalidateQueries({ queryKey: groupKeys.all() })
      onSuccess?.(data, variables, context, mutation)
    },
    ...rest,
  })
}

export const useUpdateGroupMutation = (
  options?: UseMutationOptions<
    MutationSuccessResponse,
    unknown,
    UpdateGroupRequest,
    unknown
  >
) => {
  const queryClient = useQueryClient()
  const { onSuccess, ...rest } = options ?? {}
  return useMutation({
    mutationFn: (payload: UpdateGroupRequest) => groupsApi.update(payload),
    onSuccess: (data, variables, context, mutation) => {
      queryClient.invalidateQueries({ queryKey: groupKeys.all() })
      queryClient.invalidateQueries({
        queryKey: groupKeys.detail(variables.id),
      })
      onSuccess?.(data, variables, context, mutation)
    },
    ...rest,
  })
}

export const useDeleteGroupMutation = (
  options?: UseMutationOptions<
    MutationSuccessResponse,
    unknown,
    { id: string },
    unknown
  >
) => {
  const queryClient = useQueryClient()
  const { onSuccess, ...rest } = options ?? {}
  return useMutation({
    mutationFn: ({ id }) => groupsApi.delete(id),
    onSuccess: (data, variables, context, mutation) => {
      queryClient.invalidateQueries({ queryKey: groupKeys.all() })
      onSuccess?.(data, variables, context, mutation)
    },
    ...rest,
  })
}

export const useAddGroupMemberMutation = (
  options?: UseMutationOptions<
    MutationSuccessResponse,
    unknown,
    AddGroupMemberRequest,
    unknown
  >
) => {
  const queryClient = useQueryClient()
  const { onSuccess, ...rest } = options ?? {}
  return useMutation({
    mutationFn: (payload: AddGroupMemberRequest) =>
      groupsApi.addMember(payload),
    onSuccess: (data, variables, context, mutation) => {
      queryClient.invalidateQueries({
        queryKey: groupKeys.detail(variables.group),
      })
      onSuccess?.(data, variables, context, mutation)
    },
    ...rest,
  })
}

export const useRemoveGroupMemberMutation = (
  options?: UseMutationOptions<
    MutationSuccessResponse,
    unknown,
    RemoveGroupMemberRequest,
    unknown
  >
) => {
  const queryClient = useQueryClient()
  const { onSuccess, ...rest } = options ?? {}
  return useMutation({
    mutationFn: (payload: RemoveGroupMemberRequest) =>
      groupsApi.removeMember(payload),
    onSuccess: (data, variables, context, mutation) => {
      queryClient.invalidateQueries({
        queryKey: groupKeys.detail(variables.group),
      })
      onSuccess?.(data, variables, context, mutation)
    },
    ...rest,
  })
}
