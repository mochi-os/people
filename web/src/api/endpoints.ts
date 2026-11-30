// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
import {
  getAppBasepath,
  getAppPath,
  isDomainEntityRouting,
  path,
  tryPath,
} from '@mochi/web'

// Class-level actions are addressed absolutely: on a profile URL
// (/people/<entity>) the request layer's baseURL becomes /people/<entity>/-/,
// and a relative "-/contacts" falls through to the SPA catch-all. On a domain
// route the prefix is the route's own path ("" for a whole-domain route such
// as acunningham.org), tested first: core names the app there too, but
// /people/... on that host is a path of the routed person's, which answers no
// action. A host routed to a person answers that person's actions alone, so
// the pages that ask for class actions are not shown there (PeopleLayout, the
// index route). On a direct entity URL (/<entity>) core names the app as
// well; a page that names none falls back to the app's own path, as forums
// and feeds do.
const app = isDomainEntityRouting()
  ? getAppBasepath().replace(/\/$/, '')
  : getAppPath() || '/people'
const action = (name: string) => (app ? `${app}/-/${name}` : name) // path-ok: the app path and literal action names, no data

// Entity-scoped actions name their own entity, so they are absolute and do not
// depend on which entity the page happens to have been loaded under. On a
// domain route the route's path and the entity's own path address them. The
// id goes in through path, as one encoded segment: it comes from the
// address or from another server, and one holding a `/`, `?` or `..` would
// otherwise reach a different action. One that cannot be a segment throws.
const person = (id: string, name: string) => app + path`/${id}/-/` + name

type Asset = 'avatar' | 'banner' | 'favicon' | 'style'

const endpoints = {
  contacts: {
    list: action('contacts'),
    // The friends' photos the list leaves for after it has drawn.
    photos: action('contacts/photos'),
    get: action('contacts/get'),
    create: action('contacts/create'),
    update: action('contacts/update'),
    delete: action('contacts/delete'),
    search: action('contacts/search'),
    // Other networks' people a search finds, asked beside it (contacts/search
    // then answers without waiting on their servers).
    networks: action('contacts/search/networks'),
    // What a network shows of a handle on a card (phase 17).
    handleLookup: action('contacts/handle/lookup'),
  },
  books: {
    list: action('books'),
    create: action('books/create'),
    rename: action('books/rename'),
    delete: action('books/delete'),
  },
  friends: {
    invite: action('friends/invite'),
    accept: action('friends/accept'),
    ignore: action('friends/ignore'),
    remove: action('friends/remove'),
    // Where the user stands with one person, without listing every contact.
    standing: action('friends/standing'),
  },
  preferences: {
    get: action('preferences/get'),
    set: action('preferences/set'),
  },
  users: {
    search: action('users/search'),
  },
  tokens: {
    create: action('token/create'),
    list: action('token/list'),
    delete: action('token/delete'),
  },
  groups: {
    list: action('groups/list'),
    get: action('groups/get'),
    create: action('groups/create'),
    update: action('groups/update'),
    delete: action('groups/delete'),
    memberAdd: action('groups/members/add'),
    memberRemove: action('groups/members/remove'),
  },
  person: {
    information: (id: string) => person(id, 'information'),
    // A person's image or style, as a page embeds it. The version is the
    // stamp the information carries, so a new upload is a new URL rather than
    // the one the browser has cached.
    asset: (id: string, kind: Asset, version?: string) =>
      person(id, kind) + (version ? path`?v=${version}` : ''),
    avatarSet: (id: string) => person(id, 'avatar/set'),
    bannerSet: (id: string) => person(id, 'banner/set'),
    faviconSet: (id: string) => person(id, 'favicon/set'),
    styleSet: (id: string) => person(id, 'style/set'),
    profileSet: (id: string) => person(id, 'profile/set'),
    nameSet: (id: string) => person(id, 'name/set'),
    privacySet: (id: string) => person(id, 'privacy/set'),
  },
} as const

/**
 * A person's image or style as a page embeds it, or undefined for an id that
 * cannot be one segment. Drawn during a render, where a throw would break the
 * page, so the caller shows initials or no image instead.
 */
export const personAsset = (id: string, kind: Asset, version?: string) =>
  tryPath(() => endpoints.person.asset(id, kind, version))

export default endpoints
