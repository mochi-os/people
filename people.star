# Mochi People app: identities, profiles, groups and directory search.
# Contacts, address books and the friendship handshake are in contacts.star,
# which loads after this file and uses its helpers.
# Copyright © 2026 Mochisoft OÜ
# SPDX-License-Identifier: AGPL-3.0-only
# This file is part of Mochi, licensed under the GNU AGPL v3 with the
# Mochi Application Interface Exception - see license.txt and license-exception.md.

# development(name, default) -> value: what a test sets for name on a
# development server (mochi.development.value), so a flow changes People
# without rewriting its source: "search/results" (_SEARCH_RESULTS_MAXIMUM),
# "accepts/limit" and "contacts/batch" (contacts.star's _ACCEPT_LIMIT and
# _BATCH_MAXIMUM), "senders", more apps whose friendship events are taken
# (contacts.star's _SENDERS), "assets/lifetime", how long a relayed person's
# asset is kept (asset_lifetime), and "fail/contact", which has contact_link's
# look for the person's contact find none, as one racing an event's insert
# does. default everywhere else.
def development(name, default):
	return mochi.development.value(name, default)

# decimal(value) -> bool: whether value is a non-empty ASCII decimal string.
# This is what .isdigit() was reached for, but isdigit() also accepts Unicode
# digit forms (Arabic-Indic "٣", Devanagari "३") that int() rejects,
# which aborts the action as a 500 instead of taking the guard's else branch.
def decimal(value):
	if not value:
		return False
	for c in value.elems():
		if c not in "0123456789":
			return False
	return True

# contacts_single(identity, person): leave one contact for a person several of
# the identity's contacts hold, as the unique index from schema 19 requires.
# The one kept is a friend if any is, else the oldest. Each other is deleted
# where nothing of it would be lost: it is in the same book, and every property
# of its card is on the kept one's as written, its UID and the card's own
# version stamps aside. Any other stays as a contact of its own, its card
# whole, no longer linked to the person (with that link go its friend flag,
# photo and addresses, which the kept contact holds for the person), and is
# logged for the user to merge. Each is logged in the change log as an edit
# would be, so clients that sync see it. Kept beside the schema, not with the
# contact functions in contacts.star, which loads after this file.
def contacts_single(identity, person):
	rows = mochi.db.rows("select * from contacts where identity=? and person=? order by friend desc, created, id", identity, person)
	if len(rows) < 2:
		return
	kept = rows[0]
	held = {}
	for key in contact_keys(kept):
		held[key] = True
	now = mochi.time.now()
	for row in rows[1:]:
		lossless = row["book"] == kept["book"] and all([key in held for key in contact_keys(row)])
		if lossless:
			mochi.db.execute("delete from contacts where id=?", row["id"])
		else:
			card = json.decode(row["card"], None) if row["card"] else None
			etag = mochi.crypto.hash.sha256(json.encode([card if type(card) == "list" else [], "", 0] + ([{"name": row["name"], "directory": row["directory"]}] if row["name"] or row["directory"] else [])))
			mochi.db.execute("update contacts set person='', friend=0, photo='', photographed=0, addresses='', etag=?, updated=? where id=?", etag, now, row["id"])
			mochi.log.info("people: contact %s of %s kept apart from %s, both for person %s: merge them to make one", row["id"], identity, kept["id"], person)
		if row.get("photo"):
			mochi.file.delete("photos/" + row["id"] + "." + row["photo"].split(":")[0])
		mochi.db.execute("update books set version=version+1, updated=? where id=?", now, row["book"])
		mochi.db.execute("delete from changes where contact=?", row["id"])
		mochi.db.execute("insert into changes ( identity, book, contact, deleted, created ) values ( ?, ?, ?, ?, ? )", identity, row["book"], row["id"], 1 if lossless else 0, now)

# contact_keys(row) -> list: each property of a contact's card as name and
# value, for contacts_single to tell whether one card holds another's.
def contact_keys(row):
	card = json.decode(row["card"], None) if row["card"] else None
	if type(card) != "list":
		return []
	keys = []
	for p in card:
		if type(p) != "dict":
			continue
		name = str(p.get("name", "")).upper()
		if name in ("UID", "VERSION", "PRODID", "REV", "X-MOCHI-PERSON", "X-MOCHI-FRIEND"):
			continue
		keys.append(json.encode([str(p.get("group", "")).lower(), name, p.get("params", {}), p.get("value", "")]))
	return keys

def notify(topic, object="", title="", body="", url="", sender="", event=""):
	mochi.service.call("notifications", "send", topic, object, title, body, url, mochi.app.label("notifications.topic." + topic.replace("/", ".")), sender=sender, event=event)

def database_upgrade(version):
	if version == 19:
		# The invitations the accept policy took by itself, for its rate.
		mochi.db.execute("create table if not exists accepted ( identity text not null, created integer not null )")
		mochi.db.execute("create index if not exists accepted_identity_created on accepted( identity, created )")
		# One contact per person for each identity, which a look then an
		# insert kept only while nothing raced it. Contacts already doubled
		# are made one first (contacts_single), then the index holds it.
		for row in mochi.db.rows("select identity, person from contacts where person!='' group by identity, person having count(*) > 1"):
			contacts_single(row["identity"], row["person"])
		mochi.db.execute("create unique index if not exists contacts_identity_person_unique on contacts( identity, person ) where person!=''")
	if version == 18:
		# The people the user has declined, whose later invitations are dropped.
		mochi.db.execute("create table if not exists declined ( identity text not null, person text not null, created integer not null, primary key ( identity, person ) )")
	if version == 17:
		# A friend's XMPP and Matrix addresses as their profile shows them, for
		# chat and core to know them by.
		if not [c for c in mochi.db.table("contacts") if c["name"] == "addresses"]:
			mochi.db.execute("alter table contacts add column addresses text not null default ''")
	if version == 16:
		# A slot image's type was the one its uploader's browser declared, and
		# JPEG bytes stood as image/png. Each takes the type its bytes carry;
		# one whose bytes carry no type recognised keeps what it has.
		for row in mochi.db.rows("select person, slot, content_type from images"):
			path = slot_path(row["person"], row["slot"])
			if row["slot"] not in _SLOT_CAPS or not mochi.file.exists(path):
				continue
			data = mochi.file.read(path, _SLOT_CAPS[row["slot"]])
			kind = attachment_sniff(data) if data != None else ""
			if kind and kind != row["content_type"]:
				mochi.db.execute("update images set content_type=? where person=? and slot=?", kind, row["person"], row["slot"])
	if version == 15:
		# An invitation on XMPP names the user's account it is through
		# (the federation plan, phase 25).
		if not [c for c in mochi.db.table("invites") if c["name"] == "account"]:
			mochi.db.execute("alter table invites add column account text not null default ''")
	if version == 14:
		# Every contact write replaces the contact's change row, found by contact.
		mochi.db.execute("create index if not exists changes_contact on changes( contact )")
	if version == 13:
		# A friend's cached avatar: photo is "<extension>:<hash>" for the file
		# at photos/<id>.<extension>, photographed the last fetch attempt.
		if not [c for c in mochi.db.table("contacts") if c["name"] == "photo"]:
			mochi.db.execute("alter table contacts add column photo text not null default ''")
		if not [c for c in mochi.db.table("contacts") if c["name"] == "photographed"]:
			mochi.db.execute("alter table contacts add column photographed integer not null default 0")
	if version == 12:
		# The change log forgets deletions after a retention period; pruned
		# holds how far, so a cursor from before it resyncs from scratch.
		mochi.db.execute("create table if not exists pruned ( identity text not null primary key, change integer not null default 0 )")
	if version == 11:
		# The default book is the one whose slug is "default"; choosing it by
		# creation time tied within a second. The earliest book of every
		# identity without one takes the name.
		for row in mochi.db.rows("select distinct identity from books"):
			if mochi.db.exists("select id from books where identity=? and slug='default'", row["identity"]):
				continue
			first = mochi.db.row("select id from books where identity=? order by created, id limit 1", row["identity"])
			if first:
				mochi.db.execute("update books set slug='default' where id=?", first["id"])
	if version == 10:
		# CardDAV names collections and objects: slug is the name a client chose,
		# or the fingerprint (books) and id (contacts) for rows made here. The
		# change log records every contact write for incremental sync; its row
		# id is the cursor a client keeps.
		if not [c for c in mochi.db.table("books") if c["name"] == "slug"]:
			mochi.db.execute("alter table books add column slug text not null default ''")
		if not [c for c in mochi.db.table("contacts") if c["name"] == "slug"]:
			mochi.db.execute("alter table contacts add column slug text not null default ''")
		for row in mochi.db.rows("select id from books where slug=''"):
			mochi.db.execute("update books set slug=? where id=?", mochi.entity.fingerprint(row["id"]), row["id"])
		mochi.db.execute("update contacts set slug=id where slug=''")
		mochi.db.execute("create unique index if not exists books_identity_slug on books( identity, slug )")
		mochi.db.execute("create unique index if not exists contacts_book_slug on contacts( book, slug )")
		mochi.db.execute("create table if not exists changes ( id integer primary key autoincrement, identity text not null, book text not null, contact text not null, deleted integer not null default 0, created integer not null default 0 )")
		mochi.db.execute("create index if not exists changes_identity on changes( identity, id )")
	if version == 9:
		# Contacts replace friends. An address book is an entity of class book
		# with a row here; a contact holds a vCard property list, may reference a
		# Mochi person, and carries a friend flag. Each friends row becomes a
		# friend contact with an empty book: a migration cannot create an entity,
		# so the identity's first contacts request creates the default book and
		# backfills them (book_default in contacts.star).
		mochi.db.execute("create table if not exists books ( id text not null primary key, identity text not null, version integer not null default 0, created integer not null default 0, updated integer not null default 0 )")
		mochi.db.execute("create index if not exists books_identity on books( identity )")
		mochi.db.execute("create table if not exists contacts ( id text not null primary key, book text not null default '', identity text not null, person text not null default '', friend integer not null default 0, name text not null default '', directory text not null default '', card text not null default '[]', etag text not null default '', created integer not null default 0, updated integer not null default 0, refreshed integer not null default 0 )")
		mochi.db.execute("create index if not exists contacts_identity_person on contacts( identity, person )")
		mochi.db.execute("create index if not exists contacts_book on contacts( book )")
		if mochi.db.table("friends"):
			now = mochi.time.now()
			for row in mochi.db.rows("select * from friends"):  # table-ok: the legacy table this step drops
				if mochi.db.exists("select id from contacts where identity=? and person=?", row["identity"], row["id"]):
					continue
				card = [{"name": "FN", "params": {}, "value": row["name"]}]
				etag = mochi.crypto.hash.sha256(json.encode([card, row["id"], 1]))
				mochi.db.execute("insert into contacts ( id, book, identity, person, friend, name, directory, card, etag, created, updated, refreshed ) values ( ?, '', ?, ?, 1, ?, ?, ?, ?, ?, ?, ? )",
					mochi.uid(), row["identity"], row["id"], row["name"], row["name"], json.encode(card), etag, row["created"], now, row.get("refreshed", 0))
			mochi.db.execute("drop table friends")
	if version == 8:
		# When each friend's name was last reconciled with the directory. Without
		# it action_list had no way to tell a fresh name from a stale one, so it
		# re-resolved every friend on every request.
		present = False
		for column in mochi.db.table("friends"):
			if column["name"] == "refreshed":
				present = True
		if not present:
			mochi.db.execute("alter table friends add column refreshed integer not null default 0")
	if version == 5 or version == 6 or version == 7:
		# Move slot attachments from core's store to "images/<person>/<slot>",
		# aborting without advancing if the store cannot be read yet. Idempotent, so
		# it runs at every version that may have failed mid-way.
		mochi.db.execute("create table if not exists images ( person text not null, slot text not null, content_type text not null default '', size integer not null default 0, updated integer not null default 0, primary key ( person, slot ) )")
		rows = attachment_export()
		for att in rows:
			parts = att.get("object", "").split("/")
			if len(parts) != 2 or parts[1] not in ("avatar", "banner", "favicon"):
				continue
			person, slot = parts[0], parts[1]
			destination = "images/" + person + "/" + slot
			if mochi.file.exists(destination):
				continue
			old = att.get("file", "")
			if old and mochi.file.exists(old):
				mochi.file.move(old, destination)
				mochi.db.execute("insert or replace into images ( person, slot, content_type, size, updated ) values ( ?, ?, ?, ?, ? )",
					person, slot, att.get("content_type", ""), att.get("size", 0), att.get("created", 0) or mochi.time.now())
	if version == 4:
		# Indexes no query can use: each repeats a key prefix or leads with a
		# low-cardinality column.
		for index in ["friends_id", "friends_name", "invites_identity_id", "invites_direction"]:
			mochi.db.execute("drop index if exists " + index)
	if version == 3:
		# Log of invites sent, for the rate limit in action_create. Kept apart
		# from the invites table because that one is the live relationship state:
		# cancelling an invite deletes its row, so counting those would let a
		# sender reset their own budget by cancelling and re-sending.
		mochi.db.execute("create table if not exists sent ( identity text not null, created integer not null )")
		mochi.db.execute("create index if not exists sent_identity_created on sent( identity, created )")
	if version == 2:
		# Drop the broadcast tables left in the app data DB when broadcast state moved
		# to the per-app system DB - stale copies mislead diagnosis.
		for table in ["sequence", "log", "acknowledged", "received"]:
			mochi.db.execute("drop table if exists " + table)

def database_create():
	# Address books are entities of class book; the row carries the version that
	# serves as the book's change token. Contacts hold a vCard property list in
	# card (see contacts.star); person and friend are server-owned columns, as
	# is addresses, a friend's XMPP and Matrix addresses as their profile shows
	# them, a JSON list or empty for none.
	mochi.db.execute("create table if not exists books ( id text not null primary key, identity text not null, slug text not null default '', version integer not null default 0, created integer not null default 0, updated integer not null default 0 )")
	mochi.db.execute("create index if not exists books_identity on books( identity )")
	mochi.db.execute("create unique index if not exists books_identity_slug on books( identity, slug )")
	mochi.db.execute("create table if not exists contacts ( id text not null primary key, book text not null default '', identity text not null, person text not null default '', friend integer not null default 0, name text not null default '', directory text not null default '', card text not null default '[]', etag text not null default '', slug text not null default '', photo text not null default '', photographed integer not null default 0, addresses text not null default '', created integer not null default 0, updated integer not null default 0, refreshed integer not null default 0 )")
	mochi.db.execute("create index if not exists contacts_identity_person on contacts( identity, person )")
	# One contact per person for each identity, however two requests or events
	# for them meet.
	mochi.db.execute("create unique index if not exists contacts_identity_person_unique on contacts( identity, person ) where person!=''")
	mochi.db.execute("create index if not exists contacts_book on contacts( book )")
	mochi.db.execute("create unique index if not exists contacts_book_slug on contacts( book, slug )")
	# Every contact write, latest per contact, for -/contacts/changes.
	mochi.db.execute("create table if not exists changes ( id integer primary key autoincrement, identity text not null, book text not null, contact text not null, deleted integer not null default 0, created integer not null default 0 )")
	mochi.db.execute("create index if not exists changes_identity on changes( identity, id )")
	mochi.db.execute("create index if not exists changes_contact on changes( contact )")
	mochi.db.execute("create table if not exists pruned ( identity text not null primary key, change integer not null default 0 )")
	mochi.db.execute("create table if not exists invites ( identity text not null, id text not null, direction text not null, name text not null default '', updated integer not null default 0, account text not null default '', primary key ( identity, id, direction ) )")
	mochi.db.execute("create table if not exists sent ( identity text not null, created integer not null )")
	mochi.db.execute("create index if not exists sent_identity_created on sent( identity, created )")
	# The invitations the accept policy took by itself, for its rate.
	mochi.db.execute("create table if not exists accepted ( identity text not null, created integer not null )")
	mochi.db.execute("create index if not exists accepted_identity_created on accepted( identity, created )")
	# A person whose invitation the user declined: their later invitations are
	# dropped unseen, until the user invites them.
	mochi.db.execute("create table if not exists declined ( identity text not null, person text not null, created integer not null, primary key ( identity, person ) )")
	mochi.db.execute("create table if not exists profiles ( person text not null primary key, profile text not null default '', accent text not null default '', updated integer not null default 0 )")

	# Per-slot image metadata (avatar/banner/favicon). The bytes live in file
	# storage at "images/<person>/<slot>"; this holds the content type and size.
	# One row per person and slot, so an upload replaces rather than accumulates.
	mochi.db.execute("create table if not exists images ( person text not null, slot text not null, content_type text not null default '', size integer not null default 0, updated integer not null default 0, primary key ( person, slot ) )")

# Find person entities matching a term: a full entity id, a fingerprint (hyphens
# optional), a profile URL carrying the id, or the display name. Results are
# deduped by id and are full directory entries.
# Most results any one search returns. mochi.directory.search takes no limit and
# core applies none, so a one-character query is `name like '%a%'` across the whole
# directory; every caller below then walks the result to annotate and sort it.
# A test on a development server sets another as "search/results"
# (mochi.development.value).
_SEARCH_RESULTS_MAXIMUM = 200

def people_search(search):
	seen = {}
	results = []
	limit = development("search/results", _SEARCH_RESULTS_MAXIMUM)

	def add(entry):
		if not entry or entry.get("class") != "person":
			return
		if len(results) >= limit:
			return
		id = entry.get("id")
		if not id or id in seen:
			return
		seen[id] = True
		results.append(entry)

	if mochi.text.valid(search, "entity"):
		add(mochi.directory.get(search))

	fingerprint = search.replace("-", "")
	if mochi.text.valid(fingerprint, "fingerprint"):
		for entry in mochi.directory.search("person", "", False, fingerprint=fingerprint):
			add(entry)

	# A profile URL: take the last path segment that looks like an entity id.
	if search.startswith("http://") or search.startswith("https://"):
		for part in reversed(search.rstrip("/").split("/")):
			if mochi.text.valid(part, "entity"):
				add(mochi.directory.get(part))
				break

	for entry in mochi.directory.search("person", search, False):
		add(entry)

	return results

# Search for users (for group membership)
# Supports searching by name, entity ID, fingerprint (with or without hyphens), or URL
def action_users_search(a):
	search = a.input("search", "").strip()
	if len(search) > 200:
		a.error.label(400, "errors.search_query_too_long")
		return
	if len(search) < 1:
		return {"data": {"results": []}}

	results = [{"id": entry["id"], "name": entry["name"]} for entry in people_search(search)]
	return {"data": {"results": results}}

# Service function for user search
# Supports searching by name, entity ID, fingerprint (with or without hyphens), or URL
def function_users_search(context, query):
	if not query or len(query) > 200:
		return []

	return [{"id": entry["id"], "name": entry["name"]} for entry in people_search(query.strip())]

# Service function for groups list
def function_groups_list(context):
	return mochi.group.list()

# What a hosted account's document on the fediverse shows of the person behind
# it (the federation plan, phase 15), asked by core's ActivityPub engine: the
# profile text as HTML, the avatar and banner where the person has uploaded
# them, and the accounts shown on the profile as the document's links. Nothing
# private: everything here is what the public profile page already shows.
def function_activitypub_profile(context, account, person):
	entity = get_person_entity(person)
	if not entity:
		return {}
	out = {"name": entity.get("name", "")}
	profile = get_profile_row(person)
	if profile.get("profile"):
		out["summary"] = mochi.text.markdown(profile["profile"])
	base = mochi.server.url()
	fingerprint = mochi.entity.fingerprint(person)
	if base and fingerprint:
		for slot in ("avatar", "banner"):
			if slot_attachment(person, slot):
				out[slot] = base + "/people/" + fingerprint + "/-/" + slot
	# The account the document describes is not a link of its own: its
	# address is its id, https://<domain>/~<account>.
	own = "/~" + account
	out["links"] = [{"name": network_name(acc["type"]), "url": acc["url"]} for acc in profile_accounts() if not acc["url"].endswith(own)]
	return out

# The person's avatar and banner as bytes, each {data, type}, for the profile
# record of a hosted Bluesky account, asked by core's AT Protocol engine; the
# same images the public profile page shows.
def function_profile_media(context, person):
	out = {}
	if not get_person_entity(person):
		return out
	for slot in ("avatar", "banner"):
		image = slot_attachment(person, slot)
		if not image:
			continue
		data = mochi.file.read(slot_path(person, slot), _SLOT_CAPS[slot])
		if data != None:
			out[slot] = {"data": data, "type": image.get("content_type", "")}
	return out

# The name a network is shown under on the profile's links.
def network_name(type):
	return {"mastodon": "Mastodon", "lemmy": "Lemmy", "bluesky": "Bluesky", "matrix": "Matrix", "xmpp": "XMPP", "fediverse": "ActivityPub"}.get(type, type)

# Group management actions

def action_groups(a):
	groups = mochi.group.list()
	return {"data": {"groups": groups}}

def action_group_get(a):
	id = a.input("id")
	if not id:
		a.error.label(400, "errors.missing_group_id")
		return

	group = mochi.group.get(id)
	if not group:
		a.error.label(404, "errors.group_not_found")
		return

	members = mochi.group.members(id)

	# The user's own contacts for the people in the group, read once: a
	# private friend hosted elsewhere is in no directory and not on this
	# server, so the contact the user added them by is the only name for them.
	people = [m["member"] for m in members if m["type"] == "user"]
	contacts = {}
	for i in range(0, len(people), 200):
		chunk = people[i:i + 200]
		for row in mochi.db.rows("select person, name, directory from contacts where identity=? and person in (" + ", ".join(["?"] * len(chunk)) + ")", [a.user.identity.id] + chunk):
			if row["name"] or row["directory"]:
				contacts[row["person"]] = row["name"] or row["directory"]

	# Enrich members with names. A person neither this server nor the user's
	# contacts can name, or a group that no longer exists, gets an empty name
	# for the client to label; a person also carries the fingerprint, which
	# tells the owner who it is.
	enriched_members = []
	for member in members:
		name = ""
		fingerprint = ""
		member_id = member["member"]
		if member["type"] == "user":
			# mochi.entity.name, not mochi.user.get - the latter is administrator-only
			# and raises.
			if mochi.text.valid(member_id, "entity"):
				name = mochi.entity.name(member_id) or contacts.get(member_id) or ""
				fingerprint = mochi.entity.fingerprint(member_id)
		elif member["type"] == "group":
			g = mochi.group.get(member_id)
			if g:
				name = g["name"]
		enriched_members.append({
			"member": member_id,
			"type": member["type"],
			"name": name,
			"fingerprint": fingerprint,
		})

	return {"data": {"group": group, "members": enriched_members}}

# uid(id) -> bool: whether id has the shape mochi.uid() produces - a UUIDv7 with
# its hyphens stripped, so 32 hex characters.
def uid(id):
	if len(id) != 32:
		return False
	for c in id.elems():
		if c not in "0123456789abcdef":
			return False
	return True

# length(s) -> int: how many characters s holds. len counts UTF-8 bytes, so a
# limit a person types against, and every client counts in characters, is
# measured here.
def length(s):
	return len(list(s.codepoints()))

# mochi.text.valid(..., "text") admits just under 1 MB, so without this a group
# description could be four thousand times the length of the name beside it.
_GROUP_DESCRIPTION_MAXIMUM = 4096

def action_group_create(a):
	# A supplied id (imports restoring groups) must have the uid shape: core leaves
	# mochi.group.get ungated on the assumption that a group id cannot be guessed.
	id = a.input("id", "")
	if id and not uid(id):
		a.error.label(400, "errors.invalid_group_id")
		return
	# mochi.group.create writes by primary key, so an existing id would be silently
	# overwritten.
	if id and mochi.group.get(id):
		a.error.label(409, "errors.group_exists")
		return
	if not id:
		id = mochi.uid()

	name = a.input("name")
	if not name:
		a.error.label(400, "errors.missing_group_name")
		return
	if not mochi.text.valid(name, "line"):
		a.error.label(400, "errors.invalid_group_name")
		return
	if length(name) > 255:
		a.error.label(400, "errors.group_name_too_long")
		return

	description = a.input("description", "")
	if description and not mochi.text.valid(description, "text"):
		a.error.label(400, "errors.invalid_description")
		return
	if length(description) > _GROUP_DESCRIPTION_MAXIMUM:
		a.error.label(400, "errors.group_description_too_long")
		return

	mochi.group.create(id, name, description)
	return {"data": {"id": id}}

def action_group_update(a):
	id = a.input("id")
	if not id:
		a.error.label(400, "errors.missing_group_id")
		return

	group = mochi.group.get(id)
	if not group:
		a.error.label(404, "errors.group_not_found")
		return

	# a.input() reads JSON (where "" survives) but over a form reads sent-empty as
	# None; a.inputs() tells [""] from [] but ignores JSON. Checking both covers
	# either encoding.
	def sent(field):
		return len(a.inputs(field)) > 0 or a.input(field) != None

	sent_name = sent("name")
	sent_description = sent("description")

	if not sent_name and not sent_description:
		a.error.label(400, "errors.no_fields_to_update")
		return

	name = a.input("name", "")
	description = a.input("description", "")

	if sent_name:
		if not name:
			a.error.label(400, "errors.missing_group_name")
			return
		if not mochi.text.valid(name, "line"):
			a.error.label(400, "errors.invalid_group_name")
			return
		if length(name) > 255:
			a.error.label(400, "errors.group_name_too_long")
			return

	if description and not mochi.text.valid(description, "text"):
		a.error.label(400, "errors.invalid_description")
		return
	if length(description) > _GROUP_DESCRIPTION_MAXIMUM:
		a.error.label(400, "errors.group_description_too_long")
		return

	kwargs = {}
	if sent_name:
		kwargs["name"] = name
	if sent_description:
		kwargs["description"] = description
	mochi.group.update(id, **kwargs)
	return {"data": {}}

def action_group_delete(a):
	id = a.input("id")
	if not id:
		a.error.label(400, "errors.missing_group_id")
		return

	group = mochi.group.get(id)
	if not group:
		a.error.label(404, "errors.group_not_found")
		return

	mochi.group.delete(id)
	return {"data": {}}

# Whether an entity id belongs to a person, wherever that person lives. A
# friend of the user (identity) first: one whose profile is private is in no
# directory, and core describes another user's private entity to nobody, but a
# friendship already made does not hang on the listing. Only a friend: an
# invitation links its contact to whatever id it names before anyone answers,
# while a friendship is that person's People app answering as them. Then
# local, for the user's own; then the directory, which is what -/users/search
# offers and so covers people hosted on other servers.
def person_exists(id, identity=""):
	if identity and mochi.db.exists("select id from contacts where identity=? and person=? and friend=1", identity, id):
		return True
	local = mochi.entity.info(id)
	if local:
		return local.get("class") == "person"
	entry = mochi.directory.get(id)
	return entry != None and entry.get("class") == "person"

def action_group_member_add(a):
	group = a.input("group")
	if not group:
		a.error.label(400, "errors.missing_group_id")
		return

	g = mochi.group.get(group)
	if not g:
		a.error.label(404, "errors.group_not_found")
		return

	member = a.input("member", "").strip()
	if not member or len(member) > 256:
		a.error.label(400, "errors.invalid_member_id")
		return

	type = a.input("type", "user")
	if type not in ["user", "group"]:
		a.error.label(400, "errors.invalid_member_type")
		return

	# Group "user" members are person entity ids, as -/users/search returns.
	if type == "user":
		if not mochi.text.valid(member, "entity"):
			a.error.label(400, "errors.invalid_user_id")
			return
		# Must be a PERSON, not merely something with a name. Any entity has a
		# name - a project, a wiki, a forum - so an existence check alone let a
		# container be stored as a user member and rendered as one.
		if not person_exists(member, a.user.identity.id):
			a.error.label(404, "errors.person_not_found")
			return
	elif not mochi.group.get(member):
		# Nested groups are the caller's own, so an unknown one is a mistake
		# rather than a remote lookup that might legitimately miss.
		a.error.label(404, "errors.group_not_found")
		return

	if not mochi.group.add(group, member, type):
		a.error.label(400, "errors.group_cycle")
		return
	return {"data": {}}

def action_group_member_remove(a):
	group = a.input("group")
	if not group:
		a.error.label(400, "errors.missing_group_id")
		return

	g = mochi.group.get(group)
	if not g:
		a.error.label(404, "errors.group_not_found")
		return

	member = a.input("member")
	if not member:
		a.error.label(400, "errors.missing_member_id")
		return

	mochi.group.remove(group, member)
	return {"data": {}}

# Preferences: incoming friend invite policy
_VALID_INVITE_POLICIES = ("silent", "notify", "reject", "accept")

def action_preferences_get(a):
	return {"data": {"policy": a.user.preference.get("invite_policy") or "notify"}}

def action_preferences_set(a):
	policy = a.input("policy", "").strip()
	if policy not in _VALID_INVITE_POLICIES:
		a.error.label(400, "errors.invalid_invite_policy")
		return
	a.user.preference.set("invite_policy", policy)
	return {"data": {}}

# Welcome banner on the friends list, shown until dismissed. Read only by the
# Android client.
def action_welcome(a):
	return {"data": {"seen": a.user.preference.get("people_welcome_seen") == "true"}}

def action_welcome_seen(a):
	a.user.preference.set("people_welcome_seen", "true")
	return {"data": {}}

# ---------------------------------------------------------------------------
# Person profiles: avatar / banner / favicon / markdown / style. Served as
# public :person/-/* actions and matching P2P events; other apps read them with
# mochi.remote.request(person, "people", "<event>", {}).

_AVATAR_MAX = 2 * 1024 * 1024
_BANNER_MAX = 10 * 1024 * 1024
_FAVICON_MAX = 64 * 1024
_PROFILE_MAX = 100 * 1024

_IMAGE_SLOTS = ("avatar", "banner", "favicon")
_SLOT_CAPS = {"avatar": _AVATAR_MAX, "banner": _BANNER_MAX, "favicon": _FAVICON_MAX}

# Image types a profile slot may hold. An explicit list rather than an
# "image/" prefix test, because the prefix admits any subtype a client cares to
# invent and the browser decides what to do with the ones it recognises. SVG is
# allowed: core sanitizes it and serves it under a script-blocking CSP.
_IMAGE_TYPES = (
	"image/png",
	"image/jpeg",
	"image/gif",
	"image/webp",
	"image/avif",
	"image/svg+xml",
	"image/x-icon",
	"image/vnd.microsoft.icon",
)

def is_person_owner(a, person):
	# a.owner answers for the routed entity, and core seeds the person input from
	# the same route (restoring it over any body value), so the two always name
	# one entity; the comparison keeps that a property of this handler rather
	# than of core. The class check stays because the route resolves any entity
	# by id.
	if not a.user or not a.user.identity:
		return False
	if a.entity == None or a.entity["class"] != "person":
		return False
	if person != a.entity["id"]:
		return False
	return a.owner

def slot_path(person_id, slot):
	return "images/" + person_id + "/" + slot

# slot_attachment returns a person's slot image as {id, content_type, size,
# updated}, or None. `id` is the update timestamp - a non-empty
# presence-and-cache-bust marker, since the image URL is built from the person
# id, not this value.
def slot_attachment(person_id, slot):
	row = mochi.db.row("select content_type, size, updated from images where person=? and slot=?", person_id, slot)
	if not row:
		return None
	return {"id": str(row["updated"]), "content_type": row.get("content_type", ""), "size": row.get("size", 0), "updated": row.get("updated", 0)}

def get_profile_row(person_id):
	row = mochi.db.row("select * from profiles where person=?", person_id)
	if row:
		return row
	return {"profile": "", "accent": ""}

def upsert_profile(person_id, profile=None, accent=None):
	existing = mochi.db.row("select profile, accent from profiles where person=?", person_id) or {}
	new_profile = profile if profile != None else existing.get("profile", "")
	new_accent = accent if accent != None else existing.get("accent", "")
	mochi.db.execute("insert into profiles ( person, profile, accent, updated ) values ( ?, ?, ?, ? ) on conflict ( person ) do update set profile=excluded.profile, accent=excluded.accent, updated=excluded.updated", person_id, new_profile, new_accent, mochi.time.now())

# What every reader of a person - local, remote peer, proxying app - is allowed
# to see. privacy is deliberately absent: it is the owner's own setting, and this
# dict is written straight to an anonymous P2P event, so emitting it here made
# every consumer responsible for stripping it and two of them forgot. The owner's
# own view adds it back from the local entity in action_information.
def build_information(person_id, entity):
	profile = get_profile_row(person_id)
	# Not an .get() default: Starlark evaluates arguments before the call, so the
	# fingerprint would be computed on every read and discarded whenever the
	# entity already carries one.
	fingerprint = entity.get("fingerprint")
	if not fingerprint:
		fingerprint = mochi.entity.fingerprint(person_id)
	style = {}
	if profile.get("accent"):
		style["accent"] = profile["accent"]
	out = {
		"id": entity["id"],
		"fingerprint": fingerprint,
		"name": entity.get("name", ""),
		"profile": profile.get("profile", ""),
		"style": style,
		"avatar": "",
		"banner": "",
		"favicon": "",
		"accounts": profile_accounts(),
	}
	for slot in _IMAGE_SLOTS:
		att = slot_attachment(person_id, slot)
		if att:
			out[slot] = att.get("id", "")
	return out

def profile_accounts():
	"""The person's accounts on other networks that they show on their
	profile, as the page links them: type, identifier, name and url. The
	page's links to them carry rel="me", which those networks verify by
	fetching the page, so the accounts show the profile as the person's. An
	XMPP account's link is the xmpp: address a client opens a chat with."""
	return [{"type": acc.get("type", ""), "identifier": acc.get("identifier", ""), "name": acc.get("name", ""), "url": acc["url"]} for acc in (mochi.account.profile() or []) if profile_link(acc.get("url", ""))]

# profile_link(url) -> bool: whether an account's address is one a profile
# page links: a web page, or an XMPP address.
def profile_link(url):
	return type(url) == "string" and (url.startswith("https://") or url.startswith("xmpp:"))

def get_person_entity(person_id):
	if not person_id:
		return None
	entity = mochi.entity.info(person_id)
	if not entity or entity.get("class") != "person":
		return None
	return entity

# Hex colour: #RGB or #RRGGBB
def valid_hex_colour(s):
	if not s.startswith("#"):
		return False
	rest = s[1:]
	if len(rest) != 3 and len(rest) != 6:
		return False
	for c in rest.elems():
		if c not in "0123456789abcdefABCDEF":
			return False
	return True

# === HTTP actions ===

# person_local(a, person_id) -> bool: whether the request reads the person's own
# storage, so their asset is answered from it with no stream: the routed person
# asked about by its owner, or by an anonymous caller, whom core runs with the
# owner's storage. A signed-in caller reads their own storage, which holds
# nothing of another user's person.
def person_local(a, person_id):
	if a.entity == None or a.entity.get("class") != "person" or a.entity.get("id") != person_id:
		return False
	return a.user == None or a.owner

# serve_person_asset(a, person_id, asset): answer a person this request reads
# the storage of (person_local) from its rows and files, as the person's events
# answer another server: information and style as data, a slot's bytes with the
# validator a relay sends, the favicon falling back to the avatar.
def serve_person_asset(a, person_id, asset):
	if asset == "information":
		return {"data": build_information(person_id, a.entity)}
	if asset == "style":
		profile = get_profile_row(person_id)
		return {"data": {"accent": profile["accent"]} if profile.get("accent") else {}}
	slots = (asset, "avatar") if asset == "favicon" else (asset,)
	for slot in slots:
		image = slot_attachment(person_id, slot)
		size = mochi.file.size(slot_path(person_id, slot)) if image else None
		if size == None:
			continue
		a.header("Cache-Control", "private, max-age=300")
		content_type = image.get("content_type", "")
		a.header("Content-Type", content_type if content_type in _IMAGE_TYPES else "application/octet-stream")
		a.header("ETag", '"' + str(image.get("updated", 0)) + "-" + str(size) + '"')
		a.write.file(slot_path(person_id, slot))
		return None
	a.error.label(404, "errors.asset_not_set", asset=asset, log=False)
	return None

# Stream a person asset from its owning peer, or answer one this request reads
# the storage of from that storage (person_local). Handles both binary assets
# (avatar/banner/favicon) and JSON assets (information/style).
def stream_person_asset(a, person_id, asset):
	if not person_id:
		a.error.label(404, "errors.person_not_found")
		return None
	# mochi.remote.stream aborts the action with a 500 on a malformed id; both
	# forms are valid.
	if not mochi.text.valid(person_id, "entity") and not mochi.text.valid(person_id, "fingerprint"):
		a.error.label(404, "errors.person_not_found")
		return None
	# An entity this server holds that is not a person - a feed, a forum - is
	# no person anywhere: relayed, it would only loop back here to say so.
	if a.entity != None and a.entity.get("class") != "person":
		a.error.label(404, "errors.person_not_found")
		return None
	# The person whose storage this request reads is answered from it: a
	# stream would cost a remote call, charged to the app's budget, on every
	# view of every face.
	if person_local(a, person_id):
		return serve_person_asset(a, person_id, asset)
	# Any other person is relayed through the shared asset cache, as every
	# other app's routes to people's faces are: kept five minutes in the
	# caller's storage, so a list of faces or a person's page does not pay a
	# stream to their server on every view, and a revalidation of a kept copy
	# is answered here. A person this server holds for another user is
	# relayed too, through the loop back to its owner's storage. The
	# person's server is asked anonymously: what it answers is public, and
	# the caller is no business of whoever's face is drawn.
	image = asset in _IMAGE_SLOTS
	# attachment-ok: a person's avatar, style and information are public by design (privacy limits only the directory listing); the person's own server answers for them
	return asset_serve(a, person_id, "people", asset, lifetime=development("assets/lifetime", asset_lifetime), version=a.input("v"),
		missing="errors.asset_not_set" if image else "errors.person_not_found",
		unavailable="errors.asset_unavailable" if image else "errors.person_unavailable",
		anonymous=True)

def action_information(a):
	person = a.input("person")
	out = stream_person_asset(a, person, "information")
	if not out or "data" not in out:
		return out
	# The answer is the person's server's, relayed: it is bound to the person
	# asked for - their id, or the fingerprint derived from it - so no server
	# can answer one person's address with another person's identity, kept
	# answers included. Rebuilt rather than assigned into: a decoded response
	# dict may be frozen.
	answered = out["data"]
	id = answered.get("id") if type(answered) == "dict" else None
	if type(id) != "string" or not mochi.text.valid(id, "entity") or (id != person and mochi.entity.fingerprint(id) != person):
		a.error.label(502, "errors.person_unavailable")
		return None
	data = information_shape(answered, id)
	if not data:
		a.error.label(502, "errors.person_unavailable")
		return None
	# privacy never crosses the wire (see build_information), so the owner's own
	# view reads it from the local entity instead.
	if is_person_owner(a, person):
		entity = get_person_entity(person) or {}
		data["privacy"] = entity.get("privacy", "")
	return {"data": data}

# information_shape(answered, id) -> the information a person's server answered,
# rebuilt field by field in build_information's shape, or None where it names
# no person (a name that is no display name). Each field is the type the page
# reads it as: text cut to the limit a local profile keeps, an image's stamp
# or "", an accent only where it is a colour the setter accepts,
# and each account with text fields and an address a profile links. Every other
# key is dropped, so a server cannot break its person's page elsewhere.
def information_shape(answered, id):
	name = answered.get("name")
	if type(name) != "string" or not mochi.text.valid(name, "display"):
		return None
	profile = answered.get("profile")
	style = answered.get("style")
	accent = style.get("accent") if type(style) == "dict" else None
	accounts = []
	listed = answered.get("accounts")
	for account in (listed if type(listed) in ["list", "tuple"] else []):
		if type(account) != "dict" or not profile_link(account.get("url")):
			continue
		shaped = {"url": account["url"]}
		for key in ["type", "identifier", "name"]:
			shaped[key] = account.get(key) if type(account.get(key)) == "string" else ""
		accounts.append(shaped)
	data = {
		"id": id,
		"fingerprint": mochi.entity.fingerprint(id),
		"name": name,
		"profile": mochi.text.cut(profile, _PROFILE_MAX) if type(profile) == "string" else "",
		"style": {"accent": accent} if type(accent) == "string" and valid_hex_colour(accent) else {},
		"accounts": accounts,
	}
	# An image slot holds its stamp, the time the image was set, as
	# build_information writes it (slot_attachment), or "" where none is.
	for slot in _IMAGE_SLOTS:
		value = answered.get(slot)
		data[slot] = value if type(value) == "string" and mochi.text.valid(value, "integer") else ""
	return data

def action_avatar(a):
	return stream_person_asset(a, a.input("person"), "avatar")

def action_banner(a):
	return stream_person_asset(a, a.input("person"), "banner")

def action_favicon(a):
	return stream_person_asset(a, a.input("person"), "favicon")

def profile_changed():
	"""Tell the networks the person's profile changed, so the copies other
	servers keep of their hosted accounts follow."""
	mochi.account.refresh()

def set_image(a, slot):
	person_id = a.input("person")
	if not get_person_entity(person_id):
		a.error.label(404, "errors.person_not_found")
		return
	if not is_person_owner(a, person_id):
		a.error.label(403, "errors.not_the_owner")
		return
	# Check size and type from a.file() before anything is written. The type is
	# the one the bytes carry: the browser's declaration is whatever its platform
	# guessed, and it went on to every server that relays the image.
	file = a.file("file")
	if not file:
		a.error.label(400, "errors.no_file_uploaded")
		return
	if file.get("size", 0) > _SLOT_CAPS[slot]:
		a.error.label(400, "errors.asset_too_large", slot=slot)
		return
	content_type = attachment_sniff(file.get("data"))
	if content_type not in _IMAGE_TYPES:
		a.error.label(400, "errors.asset_must_be_image", slot=slot)
		return
	# One image per slot: stream the bytes to file storage at a fixed per-slot
	# path (so an upload overwrites the previous one, no accumulation) and upsert
	# its metadata. No attachment machinery - a slot holds exactly one file. The
	# bytes land beside the slot and are renamed over it, so a view while they
	# arrive is served the old image or the new one whole, never part of either.
	upload = slot_path(person_id, slot) + ".upload"
	size = a.upload("file", upload)
	if not size:
		if mochi.file.exists(upload):
			mochi.file.delete(upload)
		a.error.label(400, "errors.no_file_uploaded")
		return
	mochi.file.move(upload, slot_path(person_id, slot))
	now = mochi.time.now()
	mochi.db.execute("insert or replace into images ( person, slot, content_type, size, updated ) values ( ?, ?, ?, ?, ? )",
		person_id, slot, content_type, size, now)
	if slot in ("avatar", "banner"):
		profile_changed()
	return {"data": {"id": str(now)}}

def action_avatar_set(a):
	return set_image(a, "avatar")

def action_banner_set(a):
	return set_image(a, "banner")

def action_favicon_set(a):
	return set_image(a, "favicon")

# The accent changes rarely and every page with a face asks for it, so a browser
# keeps it as long as it keeps the avatar.
def action_style(a):
	person = a.input("person")
	out = stream_person_asset(a, person, "style")
	# A relayed person is answered with the freshness the relay set: what is
	# left of the kept answer's lifetime.
	if out and person_local(a, person):
		a.header("Cache-Control", "private, max-age=300")
	return out

def action_style_set(a):
	person_id = a.input("person")
	if not get_person_entity(person_id):
		a.error.label(404, "errors.person_not_found")
		return
	if not is_person_owner(a, person_id):
		a.error.label(403, "errors.not_the_owner")
		return
	accent = a.input("accent", "").strip()
	if accent and not valid_hex_colour(accent):
		a.error.label(400, "errors.invalid_accent_colour")
		return
	upsert_profile(person_id, accent=accent)
	return {"data": {}}

def action_profile_set(a):
	person_id = a.input("person")
	if not get_person_entity(person_id):
		a.error.label(404, "errors.person_not_found")
		return
	if not is_person_owner(a, person_id):
		a.error.label(403, "errors.not_the_owner")
		return
	profile = a.input("profile", "")
	if length(profile) > _PROFILE_MAX:
		a.error.label(400, "errors.profile_too_long")
		return
	if profile and not mochi.text.valid(profile, "text"):
		a.error.label(400, "errors.invalid_profile")
		return
	upsert_profile(person_id, profile=profile)
	profile_changed()
	return {"data": {}}

def action_name_set(a):
	person_id = a.input("person")
	if not get_person_entity(person_id):
		a.error.label(404, "errors.person_not_found")
		return
	if not is_person_owner(a, person_id):
		a.error.label(403, "errors.not_the_owner")
		return
	name = a.input("name", "").strip()
	if not name:
		a.error.label(400, "errors.name_cannot_be_empty")
		return
	if not mochi.text.valid(name, "name"):
		a.error.label(400, "errors.invalid_name")
		return
	mochi.entity.update(person_id, name=name)
	profile_changed()
	return {"data": {}}

def action_privacy_set(a):
	person_id = a.input("person")
	if not get_person_entity(person_id):
		a.error.label(404, "errors.person_not_found")
		return
	if not is_person_owner(a, person_id):
		a.error.label(403, "errors.not_the_owner")
		return
	privacy = a.input("privacy", "")
	if privacy != "public" and privacy != "private":
		a.error.label(400, "errors.invalid_privacy")
		return
	mochi.entity.update(person_id, privacy=privacy)
	return {"data": {}}

# === Open Graph (rendered profile page) ===

def opengraph_person(params):
	person_id = params.get("entity", "") or params.get("person", "")
	og = {
		"title": mochi.app.label("opengraph.fallback.title"),
		"description": mochi.app.label("opengraph.fallback.description"),
		"type": "profile",
	}
	entity = get_person_entity(person_id)
	if not entity:
		return og
	# privacy is the right gate here, and this is the one site in the app where
	# that is true. OpenGraph meta tags ARE the indexing surface, which is
	# exactly what privacy controls - whether the entity is published to be
	# found. It is NOT an access gate: the profile itself stays readable, and
	# every other reader below is gated on ownership or on nothing at all.
	# Person entities have no mochi.access grant model, so do not "convert"
	# this to check_event_access the way feeds, forums and wikis were: with no
	# creation-time "*" view grant, that check is False for every profile and
	# every public link preview loses its name and bio. Matches opengraph_feed.
	if entity.get("privacy", "public") == "private":
		return og
	og["title"] = entity.get("name") or mochi.app.label("opengraph.fallback.title")
	# The accounts the person shows, as rel="me" links in the served HTML:
	# the network's verifier reads the page as a crawler does.
	og["links"] = [{"rel": "me", "href": acc["url"]} for acc in profile_accounts()]
	profile = get_profile_row(person_id)
	if profile.get("profile"):
		# Flatten whitespace so multi-line markdown doesn't break meta attributes
		excerpt = " ".join(profile["profile"].split()).strip()
		if length(excerpt) > 200:
			excerpt = "".join(list(excerpt.codepoints())[:197]) + "..."
		og["description"] = excerpt
	if slot_attachment(person_id, "avatar"):
		og["image"] = "-/avatar"
	return og

# === P2P events (cross-server reads) === The `error` field is a diagnostic for
# the requesting server, never shown to a user: the bridge words its own
# message. Keep these stable and English.

def event_information(e):
	person_id = e.header("to")
	entity = get_person_entity(person_id)
	if not entity:
		e.stream.write({"status": "404", "error": "Person not found"})  # i18n-ok: P2P frame to the requesting server, which shows no text
		return
	data = build_information(person_id, entity)
	# Fault point "fail/information": a JSON object of fields the answer
	# carries in place of its own, as a hostile or broken server's may.
	altered = json.decode(development("fail/information", "") or "{}", None)
	if type(altered) == "dict":
		data = dict(data)
		data.update(altered)
	e.stream.write({"status": "200", "data": data})

def serve_image_event(e, slot, fallback_slot=""):
	person_id = e.header("to")
	if not get_person_entity(person_id):
		e.stream.write({"status": "404", "error": "Person not found"})  # i18n-ok: P2P frame to the requesting server, which shows no text
		return
	# A slot is set when its row and its file both are; one whose file has gone
	# falls back as one never set does. The size is the file's own, not the
	# row's: a relay is held to it, and a row copied from older records may
	# differ.
	resolved = slot
	att = slot_attachment(person_id, slot)
	size = mochi.file.size(slot_path(person_id, slot)) if att else None
	if size == None and fallback_slot:
		resolved = fallback_slot
		att = slot_attachment(person_id, fallback_slot)
		size = mochi.file.size(slot_path(person_id, fallback_slot)) if att else None
	if not att or size == None:
		e.stream.write({"status": "404", "error": slot + " not set"})
		return
	path = slot_path(person_id, resolved)
	# updated is when the image was set, from which the relaying server builds
	# the validator a browser revalidates with. It goes out only here, after
	# every check above, so a check added there runs before any answer.
	e.stream.write({"status": "200", "content_type": att.get("content_type", "application/octet-stream"), "size": size, "updated": att.get("updated", 0)})
	e.write.file(path)

def event_avatar(e):
	serve_image_event(e, "avatar")

def event_banner(e):
	serve_image_event(e, "banner")

def event_favicon(e):
	serve_image_event(e, "favicon", "avatar")

def event_style(e):
	person_id = e.header("to")
	if not get_person_entity(person_id):
		e.stream.write({"status": "404", "error": "Person not found"})  # i18n-ok: P2P frame to the requesting server, which shows no text
		return
	profile = get_profile_row(person_id)
	style = {}
	if profile.get("accent"):
		style["accent"] = profile["accent"]
	e.stream.write({"status": "200", "data": style})
