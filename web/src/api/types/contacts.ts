// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.

// One vCard property as the server stores it. Names are protocol tokens
// (FN, EMAIL, ...) and are exempt from the single-word naming rule.
export interface Property {
  name: string
  params: Record<string, string[]>
  value: string
  // The vCard group tying the property to its siblings (item1.EMAIL and
  // item1.X-ABLabel); absent for none.
  group?: string
}

// A contacts-list row: lean, with no card. The editor fetches the card.
export interface Contact {
  id: string
  book: string
  person: string
  friend: boolean
  name: string
  directory: string
  created: number
  updated: number
  // The contact's messaging address chat can reach, with the user's account
  // that reaches it.
  message?: { address: string; account: string }
}

// How a contact stands on XMPP through one of the user's hosted XMPP
// accounts: whether the account sees their presence (to), they see the
// account's (from), both or neither, and the requests waiting either way.
export interface XmppContact {
  account: string
  identifier: string
  address: string
  subscription: 'none' | 'to' | 'from' | 'both'
  ask: boolean
  pending: boolean
}

// A single contact with its card, as contacts/get and the write actions
// return it.
export interface ContactFull extends Contact {
  card: Property[]
  etag: string
  // For each XMPP address on the card and each hosted XMPP account; only
  // contacts/get sends it.
  xmpp?: XmppContact[]
  // Whether the user's invitation to the contact's person is out; only
  // contacts/get sends it.
  invited?: boolean
}

// A row of the invites table; it has no class or created column.
interface Invite {
  identity: string
  id: string
  direction: 'from' | 'to'
  name: string
  updated: number
  // An invitation on XMPP: the user's account it is through, and the other
  // side's address.
  account?: string
  address?: string
}

// A received invite also carries what the sender cannot choose for
// themselves: their fingerprint, and the directory's name for them ('' when
// the directory does not list them).
export interface Received extends Invite {
  fingerprint: string
  directory: string
}

export interface GetContactsResponse {
  contacts: Contact[]
  received: Received[]
  sent: Invite[]
}

// Where the user stands with one person, as friends/standing answers it: the
// contact for them ('' for none), whether a friend, and an invitation either
// way.
export interface Standing {
  contact: string
  friend: boolean
  sent: boolean
  received: boolean
}

export interface GetContactResponse {
  contact: ContactFull
  // A merge preview: the contact absorbed into this one, whose card holds
  // both cards' details.
  source?: ContactFull
}

export interface CreateContactRequest {
  properties: Property[]
  // The managed names the submission replaces, any it does not carry
  // included; see MANAGED in lib/card.
  managed?: string[]
  person?: string
  book?: string
  // The contact a copy is made from, whose card the copy starts from.
  source?: string
}

export interface UpdateContactRequest {
  contact: string
  etag?: string
  properties?: Property[]
  // The managed names the submission replaces, any it does not carry
  // included; see MANAGED in lib/card.
  managed?: string[]
  book?: string
  // The contact merged into this one and deleted, as it was previewed.
  source?: { id: string; etag?: string }
}

export interface Book {
  id: string
  fingerprint: string
  name: string
  count: number
  default: boolean
  version: number
  created: number
  updated: number
}

export interface GetBooksResponse {
  books: Book[]
}

export interface CreateBookResponse {
  book: Book
}

export interface MutationSuccessResponse {
  success: boolean
  message?: string
}

type RelationshipStatus = 'friend' | 'invited' | 'pending' | 'self' | 'none'

// A directory hit from contacts/search, annotated with the caller's
// relationship to it and the id of an existing contact, if any.
export interface DirectoryPerson {
  class: string
  created: number
  data: string
  fingerprint: string
  fingerprint_hyphens: string
  id: string
  location: string
  name: string
  updated: number
  relationship?: RelationshipStatus
  contact?: string
}

/** Someone on another network a search found through the user's accounts. */
export interface NetworkPerson {
  id: string
  name: string
  /** Their messaging address, as a contact card holds it (vCard IMPP). */
  address: string
  network: string
  /** The contact already holding the address, if any. */
  contact?: string
}

export interface SearchDirectoryResponse {
  results: DirectoryPerson[]
}

export interface SearchNetworksResponse {
  networks: NetworkPerson[]
}

interface LocalUser {
  id: string
  name: string
}

export interface SearchLocalUsersResponse {
  results: LocalUser[]
}
