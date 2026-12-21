// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
// A profile's text loads its markdown packages on first use, and still shows
// when they cannot load.
import { render, screen } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

// Each test takes a fresh module, so the part's loaded state from one test
// does not carry into the next. That re-imports @mochi/web each time, which
// can take seconds on a busy machine, hence the long limits.
const wait = { timeout: 15_000 }
const limit = 20_000

beforeEach(() => {
  vi.resetModules()
})

afterEach(() => {
  vi.doUnmock('./profile-markdown-content')
})

describe('ProfileMarkdown', () => {
  it(
    'draws the text as markdown once its packages arrive',
    async () => {
      const { ProfileMarkdown } = await import('./profile-markdown')
      render(<ProfileMarkdown>{'Some **bold** text'}</ProfileMarkdown>)

      const bold = await screen.findByText('bold', {}, wait)
      expect(bold.tagName).toBe('STRONG')
    },
    limit
  )

  it(
    'shows the text as written when the packages cannot load',
    async () => {
      vi.doMock('./profile-markdown-content', () => {
        throw new Error('offline')
      })
      const { ProfileMarkdown } = await import('./profile-markdown')
      render(<ProfileMarkdown>{'Some **bold** text'}</ProfileMarkdown>)

      expect(
        await screen.findByText('Some **bold** text', {}, wait)
      ).toBeInTheDocument()
    },
    limit
  )
})
