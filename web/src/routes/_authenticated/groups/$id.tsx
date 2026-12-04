// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
import { createFileRoute } from '@tanstack/react-router'
import { groupQuery } from '@/hooks/useGroups'
import { GroupDetail } from '@/features/groups/group-detail'

export const Route = createFileRoute('/_authenticated/groups/$id')({
  // The group and its members, asked for beside the route's code. Not
  // awaited.
  loader: ({ context, params }) => {
    void context.queryClient.prefetchQuery(groupQuery(params.id))
  },
  component: GroupDetail,
})
