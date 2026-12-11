// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
import type { ComponentType } from 'react'
import { render, screen } from '@testing-library/react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { Route } from './index'

const state = vi.hoisted(() => ({
  // Whether the page is on a domain route, and the entity one names.
  routed: false,
  entity: null as { id: string; fingerprint: string } | null,
  // The fingerprint the page's path names, which a routed host may not.
  fingerprint: null as string | null,
}))

beforeEach(() => {
  state.routed = false
  state.entity = null
  state.fingerprint = null
})

// The page reads its route's search, which needs no router here.
vi.mock('@tanstack/react-router', async (original) => ({
  ...(await original<typeof import('@tanstack/react-router')>()),
  createFileRoute: () => (options: object) => ({
    ...options,
    useSearch: () => ({}),
  }),
}))

vi.mock('@mochi/web', async (original) => ({
  ...(await original<typeof import('@mochi/web')>()),
  isDomainEntityRouting: () => state.routed,
  getDomainEntity: () => state.entity,
  getEntityFingerprint: () => state.fingerprint,
}))

vi.mock('@/features/contacts', () => ({
  Contacts: () => <div data-testid='contacts' />,
}))
vi.mock('@/features/profile/public', () => ({
  PublicProfile: ({ fingerprint }: { fingerprint: string }) => (
    <div data-testid='profile'>{fingerprint}</div>
  ),
}))

function show() {
  const Page = (Route as unknown as { component: ComponentType }).component
  render(<Page />)
}

describe('the index route', () => {
  it("lists the signed-in user's contacts on the app's own path", () => {
    show()
    expect(screen.getByTestId('contacts')).toBeInTheDocument()
    expect(screen.queryByTestId('profile')).toBeNull()
  })

  // THE POINT: acunningham.org is routed to a person, and its root showed the
  // contacts list, whose class actions no such host answers.
  it("shows the routed person's page at the root of a host routed to a person", () => {
    state.routed = true
    state.entity = { id: 'routed-entity-id', fingerprint: 'abcdefghi' }
    show()
    expect(screen.getByTestId('profile')).toHaveTextContent('abcdefghi')
    expect(screen.queryByTestId('contacts')).toBeNull()
  })

  // In the shell the frame's document names no entity: the route's entity
  // comes from the shell's init, which getDomainEntity reads.
  it("takes the routed person from the domain route, not the page's path", () => {
    state.routed = true
    state.entity = { id: 'routed-entity-id', fingerprint: 'abcdefghi' }
    state.fingerprint = 'otherfprt'
    show()
    expect(screen.getByTestId('profile')).toHaveTextContent('abcdefghi')
  })

  it('lists the contacts at the root of a host routed to the People app', () => {
    state.routed = true
    show()
    expect(screen.getByTestId('contacts')).toBeInTheDocument()
    expect(screen.queryByTestId('profile')).toBeNull()
  })
})
