// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
// The router reads its basepath once, as it is made. In the shell the frame's
// document carries no routing metas and the domain route arrives with the
// shell's init message, so a router made before it takes the frame's first
// segment for the app's path.
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

const state = vi.hoisted(() => ({
  shell: true,
  // The basepath getAppBasepath answers at the moment it is asked.
  base: '/people/',
  // Resolves the shell's init message.
  arrive: null as null | (() => void),
  made: [] as Array<{ basepath: string }>,
  initialize: vi.fn(),
}))

vi.mock('@mochi/web', async (original) => ({
  ...(await original<typeof import('@mochi/web')>()),
  isInShell: () => state.shell,
  initShellBridge: () =>
    new Promise<void>((resolve) => {
      state.arrive = resolve
    }),
  getAppBasepath: () => state.base,
  startRoutePrefetch: () => {},
  useAuthStore: { getState: () => ({ initialize: state.initialize }) },
}))
vi.mock('@tanstack/react-router', async (original) => ({
  ...(await original<typeof import('@tanstack/react-router')>()),
  createRouter: (options: { basepath: string }) => {
    state.made.push(options)
    return {}
  },
  RouterProvider: () => null,
}))
vi.mock('react-dom/client', () => ({
  default: { createRoot: () => ({ render: () => {} }) },
}))
vi.mock('./routeTree.gen', () => ({ routeTree: {} }))
vi.mock('./styles/index.css', () => ({}))

beforeEach(() => {
  state.shell = true
  state.base = '/people/'
  state.arrive = null
  state.made = []
  state.initialize = vi.fn()
  const root = document.createElement('div')
  root.id = 'root'
  document.body.appendChild(root)
  vi.resetModules()
})

afterEach(() => {
  document.getElementById('root')?.remove()
})

// Each case imports the app's whole module graph afresh.
describe('main', { timeout: 30_000 }, () => {
  // THE POINT: on a host routed to a person, `/profile` in the shell showed
  // the routed person, the router having taken `/profile/` for the app's path.
  it("makes the router in the shell only once the shell's init has arrived", async () => {
    await import('./main')
    await Promise.resolve()
    expect(state.made).toEqual([])

    state.base = '/'
    state.arrive?.()
    await vi.waitFor(() => expect(state.made).toHaveLength(1))
    expect(state.made[0].basepath).toBe('/')
  })

  it('makes the router at once in the top window, after signing in from the cookie', async () => {
    state.shell = false
    await import('./main')
    await vi.waitFor(() => expect(state.made).toHaveLength(1))
    expect(state.made[0].basepath).toBe('/people/')
    expect(state.initialize).toHaveBeenCalled()
    expect(state.arrive).toBeNull()
  })
})
