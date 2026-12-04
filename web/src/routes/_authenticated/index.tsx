// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
import { createFileRoute } from '@tanstack/react-router'
import { getDomainEntity } from '@mochi/web'
import { personInformationQuery } from '@/hooks/usePerson'
import { Contacts } from '@/features/contacts'
import { PublicProfile } from '@/features/profile/public'

interface SearchParams {
  action?: string
}

export const Route = createFileRoute('/_authenticated/')({
  validateSearch: (search: Record<string, unknown>): SearchParams => ({
    action: typeof search.action === 'string' ? search.action : undefined,
  }),
  // On a host routed to a person this page is that person's, so their
  // information is asked for beside the route's code. The contacts come from
  // the layout's loader. Not awaited.
  loader: ({ context }) => {
    const entity = getDomainEntity()
    if (entity) {
      void context.queryClient.prefetchQuery(
        personInformationQuery(entity.fingerprint)
      )
    }
  },
  component: IndexPage,
})

function IndexPage() {
  const { action } = Route.useSearch()
  // A host routed to a person serves that person's page at its root: the
  // signed-in user's contacts are class actions no such host answers. A host
  // routed to the People app answers them, and lists the contacts.
  const entity = getDomainEntity()
  if (entity) return <PublicProfile fingerprint={entity.fingerprint} />
  return <Contacts autoAdd={action === 'add'} />
}
