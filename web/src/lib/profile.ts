// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
import type { Standing } from '@/api/types/contacts'

// Matches the server cap (_PROFILE_MAX = 100 * 1024 in people.star).
export const PROFILE_MAX = 100 * 1024

// A profile's length as the server counts it: in code points, so an emoji or
// any other character past the Basic Multilingual Plane counts once, not as
// the two UTF-16 units of `text.length`.
export function profileLength(text: string): number {
  let count = 0
  for (const _ of text) count++
  return count
}

// Where the viewer stands with a person, as their own server answers for that
// one person: a friend, an invitation either way, or neither. Their invitation
// comes first, since accepting it is all there is to do. Null until it loads.
export function connection(
  standing: Standing | undefined
): 'friend' | 'pending' | 'invited' | 'none' | null {
  if (!standing) return null
  if (standing.friend) return 'friend'
  if (standing.received) return 'pending'
  if (standing.sent) return 'invited'
  return 'none'
}
