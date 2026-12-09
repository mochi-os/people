// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
import { createFileRoute } from '@tanstack/react-router'
import { getDomainEntity, useAuthStore } from '@mochi/web'
import {
  booksQuery,
  contactsQuery,
  groupsQuery,
  personInformationQuery,
} from '@/lib/queries'
import { PeopleLayout } from '@/components/layout/people-layout'

export const Route = createFileRoute('/_authenticated')({
  beforeLoad: async () => {
    const store = useAuthStore.getState()
    if (!store.isInitialized) {
      await store.initialize()
    }
  },
  // What the sidebar is drawn from, asked for beside the route's code rather
  // than once the layout has mounted: the contacts and books also fill the
  // contacts, book and invitations pages, and the user's own information the
  // profile page. Not awaited: the hooks join it. A host routed to a person
  // has no sidebar and answers none of these, so asks for none; nor is there
  // a user's own anything to ask for when nobody is signed in (a person's
  // public page), the same test the layout's hooks use.
  loader: ({ context }) => {
    if (getDomainEntity()) return
    const { token, identity } = useAuthStore.getState()
    if (!token && !identity) return
    const { queryClient } = context
    void queryClient.prefetchQuery(contactsQuery())
    void queryClient.prefetchQuery(booksQuery())
    void queryClient.prefetchQuery(groupsQuery())
    if (identity) {
      void queryClient.prefetchQuery(personInformationQuery(identity))
    }
  },
  component: PeopleLayout,
})
