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
  // The entity getDomainEntity answers at the moment it is asked.
  entity: null as null | { id: string; fingerprint: string },
  // Resolves the shell's init message.
  arrive: null as null | (() => void),
  made: [] as Array<{ basepath: string }>,
  // The routers prefetching, and those whose prefetching was stopped.
  prefetching: [] as unknown[],
  stopped: [] as unknown[],
  // The routers each render mounted.
  rendered: [] as unknown[],
  // What hears the shell's messages.
  listeners: [] as Array<(message: { type: string }) => void>,
  // Clears the app's query cache.
  clear: vi.fn(),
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
  getDomainEntity: () => state.entity,
  createQueryClient: () => ({ clear: () => state.clear() }),
  onShellMessage: (listener: (message: { type: string }) => void) => {
    state.listeners.push(listener)
    return () => {}
  },
  startRoutePrefetch: (router: unknown) => {
    state.prefetching.push(router)
    return () => state.stopped.push(router)
  },
  useAuthStore: { getState: () => ({ initialize: state.initialize }) },
}))
vi.mock('@tanstack/react-router', async (original) => ({
  ...(await original<typeof import('@tanstack/react-router')>()),
  createRouter: (options: { basepath: string }) => {
    state.made.push(options)
    return { options }
  },
  RouterProvider: () => null,
}))
vi.mock('react-dom/client', () => ({
  default: {
    createRoot: () => ({
      render: (element: {
        props: { children: { props: { children: unknown } } }
      }) => {
        // StrictMode > QueryClientProvider > I18nProvider > ThemeProvider >
        // RouterProvider
        let node: unknown = element
        for (let depth = 0; depth < 4; depth++) {
          node = (node as { props: { children: unknown } }).props.children
        }
        state.rendered.push(
          (node as { props: { router: unknown } }).props.router
        )
      },
    }),
  },
}))
vi.mock('./routeTree.gen', () => ({ routeTree: {} }))
vi.mock('./styles/index.css', () => ({}))

// The shell's message reaching the page, as the bridge hands it on.
function hear(type: string) {
  for (const listener of state.listeners) listener({ type })
}

beforeEach(() => {
  state.shell = true
  state.base = '/people/'
  state.entity = null
  state.arrive = null
  state.made = []
  state.prefetching = []
  state.stopped = []
  state.rendered = []
  state.listeners = []
  state.clear = vi.fn()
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

  // The bridge stops waiting for the init after five seconds and the router
  // is made without it; the init may still come after that.
  describe('an init that comes after the bridge stopped waiting', () => {
    // The router made without the init, rendered.
    async function waited() {
      await import('./main')
      state.arrive?.()
      await vi.waitFor(() => expect(state.rendered).toHaveLength(1))
      expect(state.made[0].basepath).toBe(state.base)
    }

    // THE POINT: on a host routed to a person, the router kept the frame's
    // first segment for its basepath until the page was loaded again.
    it('has the router made again from the basepath it gives', async () => {
      await waited()
      state.base = '/'
      hear('init')
      await vi.waitFor(() => expect(state.rendered).toHaveLength(2))
      expect(state.made).toHaveLength(2)
      expect(state.made[1].basepath).toBe('/')
      expect(state.rendered[1]).not.toBe(state.rendered[0])
      expect(state.prefetching).toEqual(state.rendered)
      expect(state.stopped).toEqual([state.rendered[0]])
    })

    // THE POINT: what the pages fetched before the init was asked without the
    // route, and the router made again would have shown it from the cache.
    it('lets go of what was fetched before it', async () => {
      await waited()
      state.base = '/'
      hear('init')
      await vi.waitFor(() => expect(state.rendered).toHaveLength(2))
      expect(state.clear).toHaveBeenCalledOnce()
    })

    // THE POINT: at a routed host's root the basepath is `/` either way, and
    // the pages, which read the routed entity as they render, kept showing the
    // user's own contacts there.
    it('has the router made again when it names the routed entity under the same basepath', async () => {
      state.base = '/'
      await waited()
      state.entity = { id: 'routed-entity-id', fingerprint: 'routedfp' }
      hear('init')
      await vi.waitFor(() => expect(state.rendered).toHaveLength(2))
      expect(state.made).toHaveLength(2)
    })

    it('keeps the router when the init changes nothing it was made from', async () => {
      await waited()
      hear('init')
      hear('token-refresh')
      await new Promise((resolve) => setTimeout(resolve, 20))
      expect(state.made).toHaveLength(1)
      expect(state.rendered).toHaveLength(1)
      expect(state.stopped).toEqual([])
      expect(state.clear).not.toHaveBeenCalled()
    })
  })
})
