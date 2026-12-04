// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
// A profile's text drawn as markdown, loaded on first use by
// profile-markdown.tsx. It brings react-markdown, remark-gfm and everything
// under them.
import { markdownUrlTransform } from '@mochi/web'
import Markdown, { defaultUrlTransform } from 'react-markdown'
import remarkGfm from 'remark-gfm'

// A profile is written by the person being viewed, including strangers,
// anonymous readers of the public page, and someone whose request has not been
// accepted, so its images stay on this origin and merely showing it fetches
// nothing from a server they chose.
const urlTransform = markdownUrlTransform(defaultUrlTransform)

export function ProfileMarkdownContent({ children }: { children: string }) {
  return (
    <Markdown remarkPlugins={[remarkGfm]} urlTransform={urlTransform}>
      {children}
    </Markdown>
  )
}
