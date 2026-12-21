// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
// A profile's text, drawn as markdown. The markdown packages (react-markdown,
// remark-gfm and about 70 packages under them, some 156 KB) load when a
// profile with text first shows, not with the contacts page: that page shows
// none until the add dialog's preview asks for one. A person's page and the
// profile editor ask as they mount, so the packages come with the profile.
import { useCallback, useState } from 'react'
import { lazyPart, useLazyPart } from '@mochi/web'

const markdown = lazyPart(() => import('./profile-markdown-content'))

/** Starts loading the markdown packages ahead of the first profile shown */
// eslint-disable-next-line react-refresh/only-export-components
export function preloadProfileMarkdown() {
  markdown.preload()
}

export function ProfileMarkdown({ children }: { children: string }) {
  const [failed, setFailed] = useState(false)
  const onError = useCallback(() => setFailed(true), [])
  const loaded = useLazyPart(markdown, !failed, onError)

  // Without its packages the text still shows, as it was written. This
  // instance stays that way; one mounted later (the next profile opened, the
  // add dialog opened again) asks for them again.
  if (failed) return <p className='whitespace-pre-wrap'>{children}</p>
  if (!loaded) return null
  return (
    <loaded.ProfileMarkdownContent>{children}</loaded.ProfileMarkdownContent>
  )
}
