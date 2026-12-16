# Mochi People app: contacts, address books and friendship
# Copyright © 2026 Mochisoft OÜ
# SPDX-License-Identifier: AGPL-3.0-only
# This file is part of Mochi, licensed under the GNU AGPL v3 with the
# Mochi Application Interface Exception - see license.txt and license-exception.md.

# Loaded after people.star: notify, people_search and person_exists come from
# there. A contact is an address-book entry whose data is a lossless vCard
# property list; a contact may reference a Mochi person, and a boolean says
# whether that person is a friend. The friendship handshake keeps its name and
# its P2P events; only the container is called contacts.

# How long a friend's cached directory name is trusted before the list
# re-resolves it into the directory column. The user's own label for the
# contact is never overwritten.
_FRIEND_NAME_INTERVAL = 86400

# How many invites one identity may send per window. A person adding everyone
# they know in one sitting stays well under this; a script spraying strangers or
# walking entity ids to see which are real does not.
_INVITE_LIMIT = 30
_INVITE_WINDOW = 3600

# Pending invites received per identity. A stranger can mint a sender per
# message, so without a ceiling the table grows at core's stream rate for as
# long as a hostile peer cares to send. An invite never creates a contact until
# it is accepted, which is what keeps this cap meaningful.
_INVITE_PENDING_MAXIMUM = 200

# The apps that may send the friendship handshake: People itself, by its
# published id and as a dev install. mochi.message.send lets any app send as
# the user it runs for, so without this another installed app could invite,
# befriend or unfriend in the user's name. The sending server stamps the app;
# one that lies about it is the sender's own problem. A test on a development
# server names more as "senders" (development), so its test app can stand in
# for a hostile server's People.
_SENDERS = ("1gGcjxdhV2VjuEMLs7UZiQwMaY2jvx1ARbu8g9uqM5QeS2vFJV", "people")

# Bounds on a card made here. A value has no bound of its own beyond the
# card's: a phone's NOTE can run long, and the editor must be able to save any
# card the DAV path stored.
_CARD_MAXIMUM = 262144
_PROPERTIES_MAXIMUM = 200

# Properties the editor manages. A submission replaces these as _REPLACED
# says and leaves every other property in the card untouched, so whatever a
# phone stores survives an edit made here.
# SOCIALPROFILE (RFC 9554) carries a handle on another network, its
# SERVICE-TYPE naming the network (ActivityPub, Bluesky), so the card keeps it
# for CardDAV and feeds can offer the person as someone to follow. IMPP (RFC
# 6350) is a messaging address as a URI - xmpp:, matrix:, acct: - which chat
# can message where one of the user's accounts reaches its network. The
# X-PHONETIC names are a name's reading, as a phone's contacts hold it and
# other vCard writers name it: what Japanese, Chinese and Korean names sort by.
_MANAGED = ["FN", "N", "NICKNAME", "EMAIL", "TEL", "ADR", "BDAY", "ORG", "TITLE", "URL", "NOTE", "SOCIALPROFILE", "IMPP", "X-PHONETIC-FIRST-NAME", "X-PHONETIC-MIDDLE-NAME", "X-PHONETIC-LAST-NAME"]

# The managed properties every submission replaces. A client written before
# SOCIALPROFILE, IMPP and the phonetic names were managed - an Android app
# already installed, a phone's contacts syncing through it, the editors, which
# show no reading - sends none of them, so those are replaced only when the
# submission carries one or names it in its managed list.
_REPLACED = ["FN", "N", "NICKNAME", "EMAIL", "TEL", "ADR", "BDAY", "ORG", "TITLE", "URL", "NOTE"]

# Properties the server owns. Never accepted from a client; regenerated on read.
_RESERVED = ["X-MOCHI-PERSON", "X-MOCHI-FRIEND"]

# The DAV path stores whatever a client sends, photos included, so its ceilings
# are wider than the editor's. A phone's contact photo is tens of kilobytes.
_DAV_CARD_MAXIMUM = 524288
_DAV_PROPERTIES_MAXIMUM = 500

# One parameter value, on either path: a vCard 4 ADR carries its whole
# formatted address in LABEL.
_PARAMETER_MAXIMUM = 1024
_SLUG_MAXIMUM = 128

# The label shown for a contact, in codepoints.
_LABEL_MAXIMUM = 500

# A friend's avatar, downscaled, travels on the CardDAV card as PHOTO. Fetched
# over P2P from the friend's server when a client lists contacts - inside the
# listing for one that predates photos=0, else through -/contacts/photos just
# after it - at most this many friends per request and each at most once a day
# (_FRIEND_NAME_INTERVAL), never from a scheduled pass. The thumbnail is read
# back through this cap.
_PHOTO_FETCHES = 3
_PHOTO_MAXIMUM = 262144
_PHOTO_EXTENSIONS = {"image/jpeg": "jpg", "image/png": "png", "image/webp": "webp"}

# How long a deletion stays in the change log. A client whose cursor is older
# than what was pruned is told to start over (see action_contacts_changes).
_TOMBSTONE_RETENTION = 7776000

# === Invites ===

def invites_recent(identity):
	# Prunes as it counts, so the log stays proportional to the window rather
	# than growing for the life of the account.
	mochi.db.execute("delete from sent where created < ?", mochi.time.now() - _INVITE_WINDOW)
	row = mochi.db.row("select count(*) as sent from sent where identity=?", identity)
	return row["sent"] if row else 0

def invites_pending(identity):
	row = mochi.db.row("select count(*) as pending from invites where identity=? and direction='from'", identity)
	return row["pending"] if row else 0

# How many invitations the accept policy takes by itself per window. Past it
# an invitation waits as pending under _INVITE_PENDING_MAXIMUM, as one under
# the notify policy does: every one accepted makes a friend, a contact and a
# notification, and a stranger can mint a sender per message. A person whose
# invitations arrive at a human rate never meets it. A test on a development
# server sets another as "accepts/limit" (mochi.development.value).
_ACCEPT_LIMIT = 30
_ACCEPT_WINDOW = 3600

# accepts_allowed(identity) -> bool: whether the accept policy may take one more
# invitation now, counting it when it may. One count serves invitations on
# Mochi and on XMPP. Prunes as it counts, as invites_recent does.
def accepts_allowed(identity):
	now = mochi.time.now()
	mochi.db.execute("delete from accepted where created < ?", now - _ACCEPT_WINDOW)
	row = mochi.db.row("select count(*) as accepted from accepted where identity=?", identity)
	if row and row["accepted"] >= development("accepts/limit", _ACCEPT_LIMIT):
		return False
	mochi.db.execute("insert into accepted ( identity, created ) values ( ?, ? )", identity, now)
	return True

def invite_set(identity, id, direction, name, account=""):
	mochi.db.execute("insert into invites ( identity, id, direction, name, updated, account ) values ( ?, ?, ?, ?, ?, ? ) on conflict ( identity, id, direction ) do update set name=excluded.name, updated=excluded.updated, account=excluded.account", identity, id, direction, name, mochi.time.now(), account)

def invite_remove(identity, id, direction=None):
	# Remove the invite(s) between identity and id. direction=None removes both.
	if direction:
		mochi.db.execute("delete from invites where identity=? and id=? and direction=?", identity, id, direction)
		return
	mochi.db.execute("delete from invites where identity=? and id=?", identity, id)

# A decline is final: the declined person's later invitations are dropped
# unseen, so cancelling and inviting again cannot nag. Only the user inviting
# them lifts it. The sender is never told, as a decline is never announced.
def declined(identity, person):
	return mochi.db.exists("select person from declined where identity=? and person=?", identity, person)

def decline_set(identity, person):
	mochi.db.execute("insert into declined ( identity, person, created ) values ( ?, ?, ? ) on conflict ( identity, person ) do update set created=excluded.created", identity, person, mochi.time.now())

def decline_remove(identity, person):
	mochi.db.execute("delete from declined where identity=? and person=?", identity, person)

# occurrence(kind) -> string: a friendship notification's event key, naming
# this one invitation or acceptance. The notifications app takes a repeated key
# for a retry and refreshes the row without announcing it, so the key names the
# occurrence, never the pair of people, or a later invitation between the same
# two after a cancel would pass for a retry. A message delivered twice cannot
# notify twice, as each handler checks its own state first: an invitation
# already pending, a sender already a friend, an outgoing invitation to accept.
def occurrence(kind):
	return kind + ":" + mochi.uid()

# invited(identity, person) -> bool: whether the user's own invitation to
# person is waiting on them.
def invited(identity, person):
	return mochi.db.exists("select id from invites where identity=? and id=? and direction='to'", identity, person)

# invites_received(identity) -> list: the invitations waiting on the user. The
# name on one is the sender's own claim, so each also carries the sender's
# fingerprint and the directory's name for them, which tell the real person
# from someone using their name and photo.
def invites_received(identity):
	out = []
	for row in mochi.db.rows("select * from invites where identity=? and direction='from' order by updated desc", identity):
		invite = dict(row)
		# A request on XMPP is known by its address, which is what tells it
		# apart; it has no fingerprint and no directory entry.
		if row["id"].startswith("xmpp:"):
			invite["address"] = row["id"][len("xmpp:"):]
			invite["fingerprint"] = ""
			invite["directory"] = ""
			out.append(invite)
			continue
		info = mochi.directory.get(row["id"])
		invite["fingerprint"] = mochi.entity.fingerprint(row["id"])
		invite["directory"] = (info.get("name") if info else "") or ""
		out.append(invite)
	return out

def invites_sent(identity):
	out = []
	for row in mochi.db.rows("select * from invites where identity=? and direction='to' order by updated desc", identity):
		invite = dict(row)
		if row["id"].startswith("xmpp:"):
			invite["address"] = row["id"][len("xmpp:"):]
		out.append(invite)
	return out

# === Address books ===

# devices_sync(): tell the user's phones their contacts changed, so the Mochi
# app syncs now rather than at its next scheduled sync. Core merges a burst into
# one push; a core that predates the call leaves it to the schedule.
def devices_sync():
	if hasattr(mochi.account, "sync"):
		mochi.account.sync("contacts")

# book_touch(book, contact="", deleted=0): bump the book's version, the change
# token DAV clients compare, and log the contact's change. One row per contact
# is kept, the latest, so the log stays the size of the address book plus what
# was deleted from it.
def book_touch(book, contact="", deleted=0):
	now = mochi.time.now()
	mochi.db.execute("update books set version=version+1, updated=? where id=?", now, book)
	if contact:
		row = mochi.db.row("select identity from books where id=?", book)
		if row:
			mochi.db.execute("delete from changes where contact=?", contact)
			mochi.db.execute("insert into changes ( identity, book, contact, deleted, created ) values ( ?, ?, ?, ?, ? )", row["identity"], book, contact, deleted, now)
	devices_sync()

def book_by_slug(identity, slug):
	if not slug_valid(slug):
		return None
	return mochi.db.row("select * from books where identity=? and slug=?", identity, slug)

# slug_valid(s) -> bool: a name a DAV client may give a collection or object,
# the same character set core accepts in a path.
def slug_valid(s):
	if type(s) != "string" or not s or len(s) > _SLUG_MAXIMUM:
		return False
	for c in s.elems():
		if c not in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._~@+=-":
			return False
	return True

def book_get(identity, id):
	if not id or not mochi.text.valid(id, "entity"):
		return None
	return mochi.db.row("select * from books where identity=? and id=?", identity, id)

# The identity's default book, the one whose slug is the literal "default":
# a flag by creation time ties within a second and a book made then could
# take the default's place. Created on first use together with its entity,
# which is why the migration leaves migrated contacts with an empty book and
# this backfills them.
def book_default(identity):
	row = mochi.db.row("select id from books where identity=? and slug='default'", identity)
	if row:
		id = row["id"]
	else:
		# An identity's first two requests race here - the contacts page loads
		# its contacts and its books together - and both find no default. The
		# unique index on (identity, slug) decides: the insert is ignored for the
		# loser, which drops the entity it made and reads the winner's. Before
		# this the loser's insert failed the whole request.
		id = mochi.entity.create("book", mochi.app.label("book.default"), "private")
		now = mochi.time.now()
		mochi.db.execute("insert or ignore into books ( id, identity, slug, version, created, updated ) values ( ?, ?, 'default', 0, ?, ? )", id, identity, now, now)
		row = mochi.db.row("select id from books where identity=? and slug='default'", identity)
		if row["id"] != id:
			mochi.entity.delete(id)
			id = row["id"]
	if mochi.db.exists("select id from contacts where identity=? and book=''", identity):
		mochi.db.execute("update contacts set book=? where identity=? and book=''", id, identity)
		book_touch(id)
	return id

# ignore: let the unique index on (identity, slug) settle a race between two
# creators of the same slug; the caller reads the slug back to learn who won.
def book_insert(identity, id, slug, ignore=False):
	now = mochi.time.now()
	mochi.db.execute("insert" + (" or ignore" if ignore else "") + " into books ( id, identity, slug, version, created, updated ) values ( ?, ?, ?, 0, ?, ? )", id, identity, slug, now, now)
	devices_sync()

def book_public(identity, row, default, counts):
	return {
		"id": row["id"],
		"fingerprint": mochi.entity.fingerprint(row["id"]),
		"slug": row["slug"],
		"name": mochi.entity.name(row["id"]) or "",
		"count": counts.get(row["id"], 0),
		"default": row["id"] == default,
		"version": row["version"],
		"created": row["created"],
		"updated": row["updated"],
	}

def books_list(identity):
	default = book_default(identity)
	counts = {}
	for row in mochi.db.rows("select book, count(*) as count from contacts where identity=? group by book", identity):
		counts[row["book"]] = row["count"]
	# The default book first, then creation order: two books made within the
	# same second would otherwise fall to id order, which is random.
	out = []
	for row in mochi.db.rows("select * from books where identity=? order by created, id", identity):
		out.append(book_public(identity, row, default, counts))
	return [b for b in out if b["default"]] + [b for b in out if not b["default"]]

# === Cards ===

def card_decode(text):
	card = json.decode(text, None) if text else None
	if type(card) != "list":
		return []
	return card

def card_encode(card):
	return json.encode(card)

def property_name_valid(name):
	if type(name) != "string" or not name or len(name) > 64:
		return False
	for c in name.elems():
		if c not in "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-":
			return False
	return True

# property_normalise(p) -> dict or None: a submitted property in canonical
# form ({name, params, value} and its group when it has one, parameters
# sorted), or None when invalid. Only managed properties are accepted from the
# editor.
def property_normalise(p):
	if type(p) != "dict":
		return None
	name = p.get("name")
	if not property_name_valid(name) or name not in _MANAGED:
		return None
	value = p.get("value", "")
	if type(value) != "string":
		return None
	if value and not mochi.text.valid(value, "text"):
		return None
	params = p.get("params", {})
	if params == None:
		params = {}
	if type(params) != "dict":
		return None
	clean = {}
	for key in sorted(params.keys()):
		values = params[key]
		if not property_name_valid(key):
			return None
		if type(values) == "string":
			values = [values]
		if type(values) != "list":
			return None
		out = []
		for v in values:
			# The same bound the DAV path keeps, and no line break, which a
			# parameter cannot carry. An empty value is a parameter's own.
			if type(v) != "string" or len(v) > _PARAMETER_MAXIMUM or "\r" in v or "\n" in v:
				return None
			out.append(v)
		clean[key] = out
	entry = {"name": name, "params": clean, "value": value}
	# The group ties a property to its siblings, as item1.EMAIL to the
	# item1.X-ABLabel that names it; losing it strands the label.
	group = p.get("group", "")
	if group:
		if type(group) != "string" or not property_name_valid(group.upper()):
			return None
		entry["group"] = group
	return entry

# card_merge(card, properties, managed) -> list or None: the card with the
# managed properties the submission replaces taken from it and every other
# property kept, a submitted property with no group taking the one its
# unchanged self was in. A submission replaces _REPLACED, each name it carries
# and each name in managed. None when the submission is malformed.
def card_merge(card, properties, managed=None):
	if type(properties) != "list" or len(properties) > _PROPERTIES_MAXIMUM:
		return None
	replaced = list(_REPLACED)
	if managed != None:
		if type(managed) != "list" or len(managed) > len(_MANAGED):
			return None
		for name in managed:
			if type(name) != "string" or name not in _MANAGED:
				return None
			replaced.append(name)
	submitted = []
	for p in properties:
		clean = property_normalise(p)
		if clean == None:
			return None
		replaced.append(clean["name"])
		submitted.append(clean)
	kept = []
	# The group each managed property was in, by name and value. A client that
	# knows nothing of groups - the phone's contacts, which rebuild a card from
	# their own rows - sends a property back without one; an unchanged
	# property takes its group back, so a custom label stays with its value.
	groups = {}
	for p in card:
		if type(p) != "dict":
			continue
		name = p.get("name", "")
		if name in _MANAGED and p.get("group"):
			groups[(name, p.get("value", ""))] = p["group"]
		if name in replaced or name in _RESERVED:
			continue
		kept.append(p)
	for clean in submitted:
		if "group" not in clean:
			group = groups.get((clean["name"], clean["value"]))
			if group:
				clean["group"] = group
		kept.append(clean)
	if len(kept) > _DAV_PROPERTIES_MAXIMUM:
		return None
	return kept

# Properties a card holds one of. In a merge the surviving card's stands and
# the other card's fills a gap; the other card's UID never moves.
_SINGLE = ["FN", "N", "NICKNAME", "BDAY", "ORG", "TITLE", "VERSION", "PRODID", "REV", "KIND", "GENDER", "ANNIVERSARY", "TZ", "GEO", "PHOTO", "LOGO", "SOUND", "CLASS", "SORT-STRING", "X-PHONETIC-FIRST-NAME", "X-PHONETIC-MIDDLE-NAME", "X-PHONETIC-LAST-NAME"]

# merge_pair(first, second) -> (survivor, absorbed) or None: the card that
# survives a merge is the one linked to a Mochi person, whichever was opened.
# The other card is deleted, and deleting a linked card would end its
# friendship or cancel its invite, so two linked cards are never merged.
def merge_pair(first, second):
	if second["person"]:
		if first["person"]:
			return None
		return (second, first)
	return (first, second)

# merge_key(p) -> tuple: what makes two properties the same value. An email
# ignores case and a phone everything but its digits, so "+44 20 7946 0000"
# and "+442079460000" are one number.
def merge_key(p):
	name = p.get("name", "").upper()
	value = p.get("value", "")
	if type(value) != "string":
		value = ""
	value = value.strip()
	if name == "EMAIL":
		value = value.lower()
	elif name == "TEL":
		value = "".join([c for c in value.elems() if c in "+0123456789"])
	return (name, value)

# components(value) -> list: a structured value split on its unescaped
# semicolons, each component kept as written, escapes included, so joining
# them with ";" gives the value back.
def components(value):
	parts = []
	current = ""
	escaped = False
	for c in value.elems():
		if escaped:
			current += c
			escaped = False
		elif c == "\\":
			current += c
			escaped = True
		elif c == ";":
			parts.append(current)
			current = ""
		else:
			current += c
	parts.append(current)
	return parts

# name_fill(value, other) -> string: the name N value with each empty
# component - family, given, additional, prefix, suffix - taken from other,
# so a forename on one card and a surname on the other make one name.
def name_fill(value, other):
	if type(value) != "string" or type(other) != "string":
		return value
	mine = components(value)
	theirs = components(other)
	for i in range(len(theirs)):
		if i >= len(mine):
			mine.append("")
		if not mine[i].strip() and theirs[i].strip():
			mine[i] = theirs[i]
	return ";".join(mine)

# card_combine(first, second, photo=False) -> list: one card holding both. The
# first card's properties all stay. From the second: every email, phone,
# address, URL and other value the first lacks; a single-valued property only
# where the first has none; the parts of its name the first's leaves empty;
# its note joined to the first's. An iOS label (X-ABLABEL) follows the value
# it names, so a duplicate takes its label with it, and a group the first card
# already uses is renamed. photo says the first card shows a friend's photo,
# which a stored PHOTO would hide.
def card_combine(first, second, photo=False):
	out = []
	names = {}
	seen = {}
	used = {}
	note = -1
	for p in first:
		if type(p) != "dict" or p.get("name", "").upper() in _RESERVED:
			continue
		name = p.get("name", "").upper()
		names[name] = True
		seen[merge_key(p)] = True
		if p.get("group"):
			used[p["group"].lower()] = True
		if name == "NOTE" and note < 0:
			note = len(out)
		out.append(p)
	extra = [p for p in second if type(p) == "dict" and p.get("name", "").upper() not in _RESERVED and p.get("name", "").upper() != "UID"]
	dropped = {}
	for p in extra:
		name = p.get("name", "").upper()
		if name == "X-ABLABEL" or name == "NOTE":
			continue
		if (name in _SINGLE and name in names) or (name == "PHOTO" and photo) or merge_key(p) in seen:
			if p.get("group"):
				dropped[p["group"].lower()] = True
	renamed = {}
	number = 1
	for p in extra:
		group = p.get("group", "")
		if not group or group.lower() in dropped or group.lower() in renamed or group.lower() not in used:
			continue
		for _ in range(len(used) + len(extra) + 1):
			candidate = "item" + str(number)
			number += 1
			if candidate not in used:
				break
		used[candidate] = True
		renamed[group.lower()] = candidate
	for p in extra:
		name = p.get("name", "").upper()
		group = p.get("group", "")
		if name == "N" and name in names:
			for i in range(len(out)):
				if out[i].get("name", "").upper() == "N":
					filled = dict(out[i])
					filled["value"] = name_fill(filled.get("value", ""), p.get("value", ""))
					out[i] = filled
					break
			continue
		if group and group.lower() in dropped:
			continue
		if name == "NOTE":
			text = p.get("value", "")
			if type(text) != "string" or not text.strip():
				continue
			if note >= 0:
				existing = out[note].get("value", "")
				if text.strip() not in [part.strip() for part in existing.split("\n\n")]:
					joined = dict(out[note])
					joined["value"] = (existing + "\n\n" + text) if existing.strip() else text
					out[note] = joined
				continue
			note = len(out)
		elif name != "X-ABLABEL":
			if (name in _SINGLE and name in names) or (name == "PHOTO" and photo):
				continue
			key = merge_key(p)
			if key in seen:
				continue
			seen[key] = True
		if group and group.lower() in renamed:
			p = dict(p)
			p["group"] = renamed[group.lower()]
		out.append(p)
	return out

# card_merged(survivor, absorbed) -> list: the survivor's card holding the
# absorbed card's details too.
def card_merged(survivor, absorbed):
	return card_combine(card_decode(survivor["card"]), card_decode(absorbed["card"]), bool(survivor.get("photo")))

# card_name(card) -> string: the label for a card, from FN. The label reaches
# every friends-service caller and every list, so it is one line, bounded,
# and free of markup characters; the card keeps FN exactly as written.
def card_name(card):
	for p in card:
		if type(p) == "dict" and p.get("name") == "FN":
			return label_clean(p.get("value", ""))
	return ""

def label_clean(text):
	if type(text) != "string":
		return ""
	for c in ["\r", "\n", "\t", "<", ">"]:
		text = text.replace(c, " ")
	text = text.strip()
	letters = list(text.codepoints())
	if len(letters) > _LABEL_MAXIMUM:
		text = "".join(letters[:_LABEL_MAXIMUM]).strip()
	if not text or not mochi.text.valid(text, "name"):
		return ""
	return text

# contact_etag(card, person, friend, photo="", name="", directory="") ->
# string: the etag a DAV client compares, and a sync client holds. The photo
# stamp joins only when there is one. The names join too: a card with no FN is
# served under the label or the directory's name (dav_object), and sync
# clients show both, so a rename the directory reports must move it.
def contact_etag(card, person, friend, photo="", name="", directory=""):
	parts = [card, person, friend]
	if photo:
		parts.append(photo)
	if name or directory:
		parts.append({"name": name, "directory": directory})
	return mochi.crypto.hash.sha256(json.encode(parts))

def photo_path(id, ext):
	return "photos/" + id + "." + ext

def photo_delete(row):
	if row.get("photo"):
		mochi.file.delete(photo_path(row["id"], row["photo"].split(":")[0]))
	photo_directory_delete(row)

# photo_directory_delete(row): remove the directory named for the contact
# that each fetch made before the source was written beside the thumbnail,
# left empty once the source was deleted. A directory still holding anything
# stays, as removal takes only an empty one.
def photo_directory_delete(row):
	mochi.file.delete("photos/" + row["id"])

# photo_digest(stamp) -> string: the hash part of a photo stamp.
def photo_digest(stamp):
	return stamp.split(":")[-1] if stamp else ""

# card_unphoto(card, stamp) -> (card, bool): the card without each PHOTO whose
# bytes are the friend's photo the stamp names, and whether one went. That
# photo is the server's, added to the card it serves (card_photo); a client
# that sends the whole card back with its next change returns it, and kept as
# the client's own it would stand in for every later photo of the friend.
def card_unphoto(card, stamp):
	digest = photo_digest(stamp)
	if not digest:
		return card, False
	out = []
	for p in card:
		if type(p) == "dict" and str(p.get("name", "")).upper() == "PHOTO" and photo_bytes_digest(p.get("value", "")) == digest:
			continue
		out.append(p)
	return out, len(out) != len(card)

# photo_bytes_digest(value) -> string: the stamp's hash of the image a PHOTO
# value carries, inline base64 (vCard 3.0) or a base64 data URI (4.0); "" for
# a photo by address or one that does not decode.
def photo_bytes_digest(value):
	if type(value) != "string" or not value:
		return ""
	if value.startswith("data:"):
		if ";base64," not in value:
			return ""
		value = value.split(";base64,", 1)[1]
	elif ":" in value:
		return ""
	data = mochi.decode.base64("".join(value.split()))
	if not data:
		return ""
	return mochi.crypto.hash.sha256(data)[:16]

# photo_fetch(row) -> (stamp, ext, thumbnail), "" or None: fetch the friend's
# current avatar and downscale it, answering the new stamp ("<ext>:<hash>")
# with the thumbnail to store, "" when the friend has no avatar any more, or
# None when nothing changed or the fetch failed. Nothing is stored here: the
# fetch can take seconds, so photos_refresh writes against the contact as it
# is once it returns. The source is written to file storage beside the
# thumbnail only long enough to downscale.
def photo_fetch(row):
	photo_directory_delete(row)
	s = mochi.remote.stream(row["person"], "people", "avatar", {})
	if not s:
		return None
	header = s.read()
	if not header:
		return None
	if header.get("status") != "200":
		return "" if row.get("photo") else None
	ext = _PHOTO_EXTENSIONS.get(header.get("content_type", ""))
	if not ext:
		return None
	declared = header.get("size", 0)
	if type(declared) in ("int", "float") and declared > _AVATAR_MAX:
		return None
	source = "photos/" + row["id"] + ".source." + ext
	read = s.read.file(source, maximum=_AVATAR_MAX)
	if read <= 0 or read > _AVATAR_MAX:
		mochi.file.delete(source)
		return None
	name = mochi.image.variant(source, "thumbnail")
	data = mochi.cache.read(name, maximum=_PHOTO_MAXIMUM) if name else None
	mochi.file.delete(source)
	if not data:
		return None
	# Named for the thumbnail's bytes, not the avatar's: a WebP's is a JPEG.
	ext = _PHOTO_EXTENSIONS.get(attachment_sniff(data), ext)
	stamp = ext + ":" + mochi.crypto.hash.sha256(data)[:16]
	if stamp == row.get("photo"):
		return None
	return (stamp, ext, data)

# photos_refresh(identity, rows) -> int: refresh the photos of the friends among
# rows whose last attempt is over a day old, a few per request, answering how
# many changed. A change moves the etag and the book version so DAV clients
# fetch the card again.
def photos_refresh(identity, rows):
	stale = mochi.time.now() - _FRIEND_NAME_INTERVAL
	fetched = 0
	changed = 0
	for row in rows:
		if fetched >= _PHOTO_FETCHES:
			break
		if not row["person"] or row["friend"] != 1 or row.get("photographed", 0) > stale:
			continue
		fetched += 1
		now = mochi.time.now()
		mochi.db.execute("update contacts set photographed=? where id=?", now, row["id"])
		fetch = photo_fetch(row)
		if fetch == None:
			continue
		# The fetch took seconds with an offline friend, and the list was on
		# screen meanwhile: the contact may have been deleted, unfriended or
		# edited since rows was read. Write against it as it is now - a photo
		# on a deleted contact's id would log it changed over its tombstone,
		# one on a former friend would stay on their card, and an etag from
		# the old card would refuse the editor's next save.
		current = mochi.db.row("select * from contacts where id=? and identity=?", row["id"], identity)
		if not current or current["friend"] != 1 or current["person"] != row["person"]:
			continue
		if fetch == "":
			stamp = ""
		else:
			stamp = fetch[0]
			if stamp == current.get("photo"):
				continue
		photo_delete(current)
		if stamp:
			mochi.file.write(photo_path(current["id"], fetch[1]), fetch[2])
		# A copy of the photo now replaced that a client stored in the card
		# would hide the new one for good: it goes with the photo it copies.
		card, stripped = card_unphoto(card_decode(current["card"]), current.get("photo", ""))
		if stripped:
			mochi.db.execute("update contacts set card=? where id=?", card_encode(card), current["id"])
		etag = contact_etag(card, current["person"], current["friend"], stamp, current["name"], current["directory"])
		mochi.db.execute("update contacts set photo=?, etag=?, updated=? where id=?", stamp, etag, now, current["id"])
		row["photo"] = stamp
		row["etag"] = etag
		book_touch(current["book"], current["id"])
		changed += 1
	return changed

# === Contacts ===

def contact_get(identity, id):
	if not id or len(id) > 64:
		return None
	return mochi.db.row("select * from contacts where identity=? and id=?", identity, id)

def contact_by_person(identity, person):
	return mochi.db.row("select * from contacts where identity=? and person=?", identity, person)

def contact_by_slug(identity, book, slug):
	if not slug_valid(slug):
		return None
	return mochi.db.row("select * from contacts where identity=? and book=? and slug=?", identity, book, slug)

def contact_public(row):
	return {
		"id": row["id"],
		"book": row["book"],
		# The name a sync client gave the contact when it created it (its id
		# otherwise), so the client can recognise its own creates on download.
		"slug": row["slug"],
		"person": row["person"],
		"friend": row["friend"] == 1,
		"name": row["name"],
		"directory": row["directory"],
		"created": row["created"],
		"updated": row["updated"],
	}

def contact_full(row):
	out = contact_public(row)
	out["card"] = card_photo(row, card_decode(row["card"]))
	out["etag"] = row["etag"]
	return out

# card_photo(row, card) -> list: the card with the cached friend photo added
# as PHOTO, unless the client stored a photo of its own. vCard 3.0 carries it
# inline base64 with a type; 4.0 as a data URI. The stored card never holds
# it, so the etag does not depend on the bytes, only on the photo stamp.
def card_photo(row, card):
	if not row.get("photo"):
		return card
	version = "3.0"
	for p in card:
		if type(p) != "dict":
			continue
		if p.get("name") == "PHOTO":
			return card
		if p.get("name") == "VERSION":
			version = p.get("value", "3.0")
	ext = row["photo"].split(":")[0]
	data = mochi.file.read(photo_path(row["id"], ext), _PHOTO_MAXIMUM)
	if not data:
		return card
	mime = mochi.file.type(photo_path(row["id"], ext))
	out = list(card)
	if version == "4.0":
		out.append({"name": "PHOTO", "params": {}, "value": "data:" + mime + ";base64," + mochi.encode.base64(data)})
	else:
		out.append({"name": "PHOTO", "params": {"ENCODING": ["b"], "TYPE": [mime.split("/")[-1].upper()]}, "value": mochi.encode.base64(data)})
	return out

def friend_projection(row):
	# The row shape the friends service has always returned: id is the person
	# entity id, name the user's label.
	return {"identity": row["identity"], "id": row["person"], "name": row["name"], "class": "person", "created": row["created"], "refreshed": row["refreshed"]}

# contact_insert(identity, book, person, friend, name, directory, card, slug="") -> row | None
# The slug is the name a DAV client chose; a contact made here is named by its id.
# None when the book already holds a contact at slug, or the identity one for
# the person: one another request made between the caller's look for it and
# this insert, which the unique indexes on (book, slug) and (identity, person)
# keep out rather than failing the request.
def contact_insert(identity, book, person, friend, name, directory, card, slug=""):
	id = mochi.uid()
	now = mochi.time.now()
	encoded = card_encode(card)
	etag = contact_etag(card, person, friend, "", name, directory)
	# refreshed stays 0: a name that arrived in an invite is the sender's own
	# claim, so the first listing re-resolves the directory name straight away
	# rather than trusting the claim for a day.
	mochi.db.execute("insert or ignore into contacts ( id, book, identity, person, friend, name, directory, card, etag, slug, created, updated, refreshed ) values ( ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0 )",
		id, book, identity, person, friend, name, directory, encoded, etag, slug or id, now, now)
	row = contact_get(identity, id)
	if not row:
		return None
	book_touch(book, id)
	return row

# contact_link(identity, person, name) -> row: the contact for a Mochi person,
# created in the default book when there is none. The friend flag is untouched;
# name is the invite's self-asserted name and seeds both the label and the
# directory column of a new row.
def contact_link(identity, person, name, book=""):
	row = None if development("fail/contact", False) else contact_by_person(identity, person)
	if row:
		return row
	card = [{"name": "FN", "params": {}, "value": name}] if name else []
	# A request and an event for the same person at once both find none: the
	# unique index on (identity, person) keeps the second insert out, and it
	# takes the first's contact.
	return contact_insert(identity, book or book_default(identity), person, 0, name, name, card) or contact_by_person(identity, person)

# contact_person_set(row, person, name): link an existing contact to a Mochi
# person. The user's label stays; the directory column takes the name the
# directory gave and refreshed resets so the next listing checks it.
def contact_person_set(row, person, name):
	etag = contact_etag(card_decode(row["card"]), person, row["friend"], row.get("photo", ""), row["name"], name)
	# Not where another contact took the person since the caller looked: the
	# unique index on (identity, person) would abort the request, and that
	# contact is the person's.
	if mochi.db.execute("update or ignore contacts set person=?, directory=?, refreshed=0, etag=?, updated=? where id=?", person, name, etag, mochi.time.now(), row["id"]):
		book_touch(row["book"], row["id"])

# contact_friend_set(identity, person, friend, name="", book="") -> row: link the
# contact and set its friend flag. A name refreshes the directory column, never
# the user's label. A contact made here goes in book, else the default one.
def contact_friend_set(identity, person, friend, name="", book=""):
	row = contact_link(identity, person, name, book)
	card = card_decode(row["card"])
	# The cached photo is a friend's; it goes when the friendship does, a copy
	# of it a client stored in the card with it, and photographed resets so a
	# new friendship fetches it straight away.
	photo = row.get("photo", "") if friend else ""
	if not friend:
		photo_delete(row)
		card, stripped = card_unphoto(card, row.get("photo", ""))
		if stripped:
			mochi.db.execute("update contacts set card=? where id=?", card_encode(card), row["id"])
	etag = contact_etag(card, person, friend, photo, row["name"], name or row["directory"])
	now = mochi.time.now()
	# A friend's addresses are theirs to give, and go with the friendship.
	addresses = row.get("addresses", "") if friend else ""
	if name:
		# The name is the peer's claim: it fills the directory column for now and
		# refreshed is left alone, so the next listing checks it against the directory.
		mochi.db.execute("update contacts set friend=?, directory=?, photo=?, photographed=0, addresses=?, etag=?, updated=? where id=?", friend, name, photo, addresses, etag, now, row["id"])
	else:
		mochi.db.execute("update contacts set friend=?, photo=?, photographed=0, addresses=?, etag=?, updated=? where id=?", friend, photo, addresses, etag, now, row["id"])
	book_touch(row["book"], row["id"])
	return contact_get(identity, row["id"])

# friend_release(identity, row): end what a contact holds with its person on
# Mochi. A friendship is removed and a pending outgoing invite cancelled, on
# both sides.
def friend_release(identity, row):
	person = row["person"]
	if not person:
		return
	if row["friend"] == 1:
		mochi.message.send({"from": identity, "to": person, "service": "friends", "event": "friend/remove"})
	elif mochi.db.exists("select id from invites where identity=? and id=? and direction='to'", identity, person):
		mochi.message.send({"from": identity, "to": person, "service": "friends", "event": "friend/cancel"})
	invite_remove(identity, person)

# contact_delete(identity, row, match="") -> bool: remove a contact from the
# book it was read in. A friend contact ends the friendship; a pending outgoing
# invite is cancelled. match, the version a caller's precondition named,
# removes it only while it is still at that version. The contact is deleted
# before anything of it is released, so one written or moved since keeps it
# all; what it holds on the user's XMPP roster is read before that, and left
# as it is where the user has withdrawn the app's leave to the roster
# (xmpp_held); and its deletion is logged first of what follows, so one a
# release cut off part way is still told to the clients that sync. Answers
# whether it was deleted.
def contact_delete(identity, row, match=""):
	held = xmpp_held(row)
	if not mochi.db.execute("delete from contacts where id=? and identity=? and book=? and slug=?" + (" and etag=?" if match else ""), row["id"], identity, row["book"], row["slug"], *([match] if match else [])):
		return False
	book_touch(row["book"], row["id"], 1)
	changes_prune(identity)
	friend_release(identity, row)
	photo_delete(row)
	xmpp_release(identity, row, held)
	return True

# changes_prune(identity): drop deletions older than the retention, and record
# the newest pruned row as the identity's floor. A cursor below the floor may
# have missed a deletion, so the change log answers it with a reset.
def changes_prune(identity):
	old = mochi.db.row("select max(id) as id from changes where identity=? and deleted=1 and created<?", identity, mochi.time.now() - _TOMBSTONE_RETENTION)
	if not old or not old["id"]:
		return
	mochi.db.execute("delete from changes where identity=? and deleted=1 and id<=?", identity, old["id"])
	mochi.db.execute("insert into pruned ( identity, change ) values ( ?, ? ) on conflict( identity ) do update set change=max( change, excluded.change )", identity, old["id"])

# contacts_refresh(identity, rows): re-resolve stale directory names. The
# directory is the authority on a person's current name; reading it per row on
# every request made this route O(contacts) directory reads, so only rows past
# the interval are re-read, and the result goes into the directory column. A
# new name moves the etag and the book logs the change, so DAV and sync
# clients both fetch it.
def contacts_refresh(identity, rows):
	stale = mochi.time.now() - _FRIEND_NAME_INTERVAL
	for row in rows:
		if not row["person"] or row.get("refreshed", 0) > stale:
			continue
		info = mochi.directory.get(row["person"])
		name = info.get("name") if info else None
		now = mochi.time.now()
		if not name or name == row["directory"]:
			mochi.db.execute("update contacts set refreshed=? where id=?", now, row["id"])
			continue
		# The directory read can be slow, and the contact may have been edited
		# meanwhile: the etag is from the card as it is now, and written only
		# over the one it was computed against.
		current = mochi.db.row("select * from contacts where id=? and identity=?", row["id"], identity)
		if not current:
			continue
		etag = contact_etag(card_decode(current["card"]), current["person"], current["friend"], current.get("photo", ""), current["name"], name)
		mochi.db.execute("update contacts set directory=?, etag=?, refreshed=?, updated=? where id=? and etag=?", name, etag, now, now, current["id"], current["etag"])
		if not mochi.db.exists("select id from contacts where id=? and etag=?", current["id"], etag):
			continue
		row["directory"] = name
		row["etag"] = etag
		row["updated"] = now
		book_touch(current["book"], current["id"])

def contacts_rows(identity, book=""):
	if book:
		return mochi.db.rows("select * from contacts where identity=? and book=? order by created, id", identity, book)
	return mochi.db.rows("select * from contacts where identity=? order by created, id", identity)

def body_json(a):
	if not a.body:
		return None
	body = json.decode(a.body, None)
	return body if type(body) == "dict" else None

def person_input(a):
	return a.input("person")

# === Actions: contacts ===

def action_contacts(a):
	identity = a.user.identity.id
	book_default(identity)
	book = a.input("book", "")
	if book and not book_get(identity, book):
		a.error.label(404, "errors.book_not_found")
		return
	rows = contacts_rows(identity, book)
	contacts_refresh(identity, rows)
	# A friend's photo is a fetch from their server, five seconds when it is
	# offline. A client that asks -/contacts/photos once the list is drawn sends
	# photos=0, so the list never waits; one that predates it still gets the
	# fetch here.
	if a.input("photos") != "0":
		photos_refresh(identity, rows)
	contacts = []
	reachable = {}
	for row in rows:
		contact = contact_public(row)
		message = contact_message(row, reachable)
		if message:
			contact["message"] = message
		contacts.append(contact)
	return {"data": {
		"contacts": contacts,
		"received": invites_received(identity),
		"sent": invites_sent(identity),
	}}

# action_contacts_photos: fetch the friends' photos a listing with photos=0 left
# stale, asked once the list is drawn, answering how many changed so the client
# reloads the list only then.
def action_contacts_photos(a):
	identity = a.user.identity.id
	book = a.input("book", "")
	if book and not book_get(identity, book):
		a.error.label(404, "errors.book_not_found")
		return
	return {"data": {"changed": photos_refresh(identity, contacts_rows(identity, book))}}

def contact_message(row, reachable):
	"""The contact's first messaging address chat can reach, with the account
	that reaches it: {address, account}, or None. Chat is asked once per
	scheme, since what reaches an address is the user's account on its
	network."""
	if "IMPP" not in (row.get("card") or ""):
		return None
	for p in card_decode(row["card"]):
		if type(p) != "dict" or str(p.get("name", "")).upper() != "IMPP":
			continue
		address = str(p.get("value", "") or "").strip()
		scheme = address.split(":", 1)[0].lower() if ":" in address else ""
		if not scheme or len(address) > 500:
			continue
		if scheme not in reachable:
			reachable[scheme] = mochi.service.call("chat", "reachable", address) or []
		if reachable[scheme]:
			return {"address": address, "account": reachable[scheme][0]["id"]}
	return None

def action_contact_handle_lookup(a):
	"""What a network shows of a handle on a contact's card (phase 17): the
	person's name, avatar, page and address, or nothing where the network
	does not answer."""
	if not a.user:
		a.error.label(401, "errors.not_logged_in")
		return
	# Signed in with no identity is a refusal, not an ended session: a 401
	# would sign every client out.
	if not a.user.identity or not a.user.identity.id:
		a.error.label(403, "errors.identity_required")
		return
	handle = (a.input("handle") or "").strip()
	if not handle or len(handle) > 500 or " " in handle:
		a.error.label(400, "errors.invalid_handle")
		return
	found = mochi.account.resolve(handle)
	if not found:
		return {"data": {}}
	return {"data": {"id": found.get("id", ""), "name": found.get("name", ""), "avatar": found.get("avatar", ""), "page": found.get("url", ""), "address": found.get("address", ""), "network": found.get("network", "")}}

def action_contact_get(a):
	identity = a.user.identity.id
	row = contact_get(identity, a.input("contact", ""))
	if not row:
		a.error.label(404, "errors.contact_not_found")
		return
	source = a.input("source", "")
	if not source:
		contact = contact_full(row)
		contact["xmpp"] = contact_xmpp(row)
		# Whether the user's invitation to the contact's person is out, so the
		# editor's friend switch need not list every contact to learn it.
		contact["invited"] = row["friend"] != 1 and bool(row["person"]) and invited(identity, row["person"])
		return {"data": {"contact": contact}}
	# A merge is previewed here: the contact that survives, its card holding
	# both cards' details, and the contact it absorbs.
	pair = merge_rows(a, identity, row, source)
	if not pair:
		return
	survivor, absorbed = pair
	out = contact_full(survivor)
	out["card"] = card_photo(survivor, card_merged(survivor, absorbed))
	return {"data": {"contact": out, "source": contact_full(absorbed)}}

# merge_rows(a, identity, row, source) -> (survivor, absorbed) or None, having
# answered the error: the pair for merging row with the contact source names.
def merge_rows(a, identity, row, source):
	other = contact_get(identity, source)
	if not other:
		a.error.label(404, "errors.contact_not_found")
		return None
	if other["id"] == row["id"]:
		a.error.label(400, "errors.contact_same")
		return None
	pair = merge_pair(row, other)
	if not pair:
		a.error.label(409, "errors.contacts_linked")
		return None
	return pair

def action_contact_create(a):
	identity = a.user.identity.id
	body = body_json(a)
	if body == None:
		a.error.label(400, "errors.invalid_properties")
		return
	# A copy names the contact it was made from and starts from that card, so
	# what the editor does not show - a photo, a client's own fields, the
	# labels it groups values under - comes with it, while the editor's own
	# properties replace the card's. The card's UID stays with the original.
	base = []
	source = body.get("source", "")
	if source:
		if type(source) != "string":
			a.error.label(400, "errors.missing_contact_id")
			return
		original = contact_get(identity, source)
		if not original:
			a.error.label(404, "errors.contact_not_found")
			return
		base = [p for p in card_decode(original["card"]) if type(p) == "dict" and p.get("name") != "UID"]
	card = card_merge(base, body.get("properties", []), body.get("managed"))
	if card == None:
		a.error.label(400, "errors.invalid_properties")
		return
	# A copied card may carry the photo a phone stored, as an updated one may.
	if len(card_encode(card)) > (_DAV_CARD_MAXIMUM if source else _CARD_MAXIMUM):
		a.error.label(400, "errors.contact_too_large")
		return
	person = body.get("person", "")
	if person == None:
		person = ""
	if person:
		if type(person) != "string" or not mochi.text.valid(person, "entity"):
			a.error.label(400, "errors.invalid_friend_id_format")
			return
		if person == identity:
			a.error.label(400, "errors.cannot_add_yourself")
			return
		if not person_exists(person):
			a.error.label(404, "errors.person_not_found")
			return
		if contact_by_person(identity, person):
			a.error.label(409, "errors.contact_exists")
			return
	name = card_name(card)
	if not name:
		a.error.label(400, "errors.missing_contact_name")
		return
	book = body.get("book", "")
	if book:
		if type(book) != "string" or not book_get(identity, book):
			a.error.label(404, "errors.book_not_found")
			return
	else:
		book = book_default(identity)
	# A sync client names the contact itself, so that a create whose answer
	# was lost can be sent again: the retry finds the contact it made.
	slug = body.get("slug", "")
	if slug:
		if not slug_valid(slug):
			a.error.label(400, "errors.invalid_properties")
			return
		existing = contact_by_slug(identity, book, slug)
		if existing:
			return {"data": {"contact": contact_full(existing)}}
	directory = ""
	if person:
		info = mochi.directory.get(person)
		directory = info.get("name", "") if info else ""
	row = contact_insert(identity, book, person, 0, name, directory, card, slug)
	if not row:
		# Another create at the same name landed first, a retry racing its
		# original: answer with the contact it made, as a retry finding it
		# above is answered.
		row = contact_by_slug(identity, book, slug)
		if not row:
			a.error.label(409, "errors.contact_exists")
			return
	return {"data": {"contact": contact_full(row)}}

def action_contact_update(a):
	identity = a.user.identity.id
	body = body_json(a)
	if body == None:
		a.error.label(400, "errors.invalid_properties")
		return
	contact = body.get("contact", "")
	if type(contact) != "string" or not contact:
		a.error.label(400, "errors.missing_contact_id")
		return
	row = contact_get(identity, contact)
	if not row:
		a.error.label(404, "errors.contact_not_found")
		return
	# Compare-and-swap on the etag: two devices can write the same card within
	# a second, and nothing serialises actions for one user and app.
	expected = body.get("etag", "")
	if expected and expected != row["etag"]:
		a.error.label(412, "errors.contact_changed")
		return
	# A merge names the contact absorbed into this one. The survivor takes the
	# absorbed card's details, the submission replaces the managed properties
	# as it does for any update, and the absorbed contact is then deleted.
	absorbed = None
	source = body.get("source")
	if source != None:
		if type(source) != "dict" or type(source.get("id")) != "string" or not source["id"]:
			a.error.label(400, "errors.missing_contact_id")
			return
		pair = merge_rows(a, identity, row, source["id"])
		if not pair:
			return
		match = source.get("etag", "")
		if match and match != (pair[1] if pair[0]["id"] == row["id"] else pair[0])["etag"]:
			a.error.label(412, "errors.contact_changed")
			return
		row, absorbed = pair
	card = card_merged(row, absorbed) if absorbed else card_decode(row["card"])
	if "properties" in body:
		card = card_merge(card, body.get("properties"), body.get("managed"))
		if card == None:
			a.error.label(400, "errors.invalid_properties")
			return
	if len(card_encode(card)) > _DAV_CARD_MAXIMUM:
		a.error.label(400, "errors.contact_too_large")
		return
	name = card_name(card)
	if not name and not row["person"]:
		a.error.label(400, "errors.missing_contact_name")
		return
	if not name:
		name = row["name"]
	book = body.get("book", "") or row["book"]
	slug = row["slug"]
	if book != row["book"]:
		if type(book) != "string" or not book_get(identity, book):
			a.error.label(404, "errors.book_not_found")
			return
		# A DAV client named the contact within its old book; another object
		# there may already hold that name in the new one.
		if contact_by_slug(identity, book, slug):
			slug = row["id"]
			if contact_by_slug(identity, book, slug):
				a.error.label(409, "errors.contact_exists")
				return
	etag = contact_etag(card, row["person"], row["friend"], row.get("photo", ""), name, row["directory"])
	now = mochi.time.now()
	# Only while the contact is where and as it was read: the etag does not
	# name the book, so a move made meanwhile is told by the address alone. The
	# same edit sent twice at once is done.
	written = mochi.db.execute("update contacts set book=?, slug=?, name=?, card=?, etag=?, updated=? where id=? and identity=? and etag=? and book=? and slug=?",
		book, slug, name, card_encode(card), etag, now, row["id"], identity, row["etag"], row["book"], row["slug"])
	after = contact_get(identity, row["id"])
	if not after or (not written and (after["etag"] != etag or after["book"] != book)):
		a.error.label(412, "errors.contact_changed")
		return
	book_touch(book, row["id"])
	if book != row["book"]:
		book_touch(row["book"])
	# The absorbed contact holds no person, so deleting it ends nothing. It
	# goes only as it was merged, from where it was read: one changed or moved
	# to another book since is left in place, where the merge loses nothing.
	if absorbed:
		if mochi.db.execute("delete from contacts where id=? and identity=? and etag=? and book=? and slug=?", absorbed["id"], identity, absorbed["etag"], absorbed["book"], absorbed["slug"]):
			photo_delete(absorbed)
			book_touch(absorbed["book"], absorbed["id"], 1)
			changes_prune(identity)
	return {"data": {"contact": contact_full(after)}}

def action_contact_delete(a):
	identity = a.user.identity.id
	contact = a.input("contact", "")
	if not contact:
		a.error.label(400, "errors.missing_contact_id")
		return
	expected = a.input("etag", "")
	# The contact is named by itself, not by its book: one moved to another
	# meanwhile is deleted there.
	for attempt in range(2):
		row = contact_get(identity, contact)
		if not row:
			a.error.label(404, "errors.contact_not_found")
			return
		if expected and expected != row["etag"]:
			a.error.label(412, "errors.contact_changed")
			return
		if contact_delete(identity, row, expected):
			return {"data": {}}
	a.error.label(412, "errors.contact_changed")

# Search the directory for people to add or invite. Each hit carries the
# caller's relationship to it and the id of an existing contact, if any.
def search_annotated(identity, search):
	results = people_search(search)
	contacts = {}
	for row in mochi.db.rows("select id, person, friend from contacts where identity=? and person<>''", identity):
		contacts[row["person"]] = row
	sent = {}
	for invite in mochi.db.rows("select id from invites where identity=? and direction='to'", identity):
		sent[invite["id"]] = True
	received = {}
	for invite in mochi.db.rows("select id from invites where identity=? and direction='from'", identity):
		received[invite["id"]] = True
	out = []
	for result in results:
		id = result["id"]
		contact = contacts.get(id)
		if id == identity:
			status = "self"
		elif contact and contact["friend"] == 1:
			status = "friend"
		elif id in sent:
			status = "invited"
		elif id in received:
			status = "pending"
		else:
			status = "none"
		result["relationship"] = status
		result["contact"] = contact["id"] if contact else ""
		out.append(result)
	# Name, then oldest first - so an impersonator cannot sort above the original.
	# sortkey folds accents as well as case, unlike .lower().
	def sort_key(r):
		return (mochi.text.sortkey(r.get("name", "")), r.get("created", 0))
	return sorted(out, key=sort_key)

def action_contact_search(a):
	identity = a.user.identity.id
	search = a.input("search", "").strip()
	if len(search) > 200:
		a.error.label(400, "errors.search_query_too_long")
		return
	# An empty query reaches the directory as `name like '%%'`, and core applies
	# no LIMIT, so one request would return every person in the directory.
	if len(search) < 1:
		return {"data": {"results": [], "networks": []}}
	# A client that asks contacts/search/networks for other networks' people
	# says so, and has this answer without waiting on their servers. The field
	# stays for the Android releases from before that action.
	networks = [] if a.input("networks") == "separate" else network_people(identity, search)
	return {"data": {"results": search_annotated(identity, search), "networks": networks}}

def action_contact_search_networks(a):
	"""People on other networks a search finds through the user's accounts,
	asked beside contacts/search so the directory's answer does not wait on
	other networks' servers."""
	identity = a.user.identity.id
	search = a.input("search", "").strip()
	if len(search) > 200:
		a.error.label(400, "errors.search_query_too_long")
		return
	if len(search) < 1:
		return {"data": {"networks": []}}
	return {"data": {"networks": network_people(identity, search)}}

def address_key(address):
	"""A messaging address as two contacts' are compared: a Matrix address the
	same whether written @name:host or matrix:u/name:host."""
	value = str(address or "").strip().lower()
	if value.startswith("matrix:u/"):
		value = "@" + value[len("matrix:u/"):]
	return value

def contacts_addresses(identity):
	"""Each messaging address on the user's contacts (vCard IMPP), and each a
	friend's profile shows, compared as address_key does, with the contact it
	is on."""
	out = {}
	for row in contacts_rows(identity):
		for key in addresses_of(row):
			if key not in out:
				out[key] = row["id"]
		if "IMPP" not in (row.get("card") or ""):
			continue
		for p in card_decode(row["card"]):
			if type(p) == "dict" and str(p.get("name", "")).upper() == "IMPP":
				key = address_key(p.get("value"))
				if key and key not in out:
					out[key] = row["id"]
	return out

def network_people(identity, search):
	"""People on other networks a search finds through the user's accounts,
	which chat holds (phase 24): each {id, name, address, network} and the
	contact already holding their address, if any."""
	found = mochi.service.call("chat", "directory", search) or []
	known = contacts_addresses(identity)
	out = []
	for p in found:
		if type(p) != "dict" or not p.get("address"):
			continue
		out.append({"id": str(p.get("id", "")), "name": str(p.get("name", "")), "address": str(p["address"]), "network": str(p.get("network", "")), "contact": known.get(address_key(p["address"]), "")})
	return out

def function_contacts_known(context, identity, address):
	"""Whether a messaging address is on one of the user's contacts, for chat
	to tell an invitation from someone the user knows."""
	key = address_key(address)
	if not identity or not key:
		return False
	return key in contacts_addresses(identity)

# === Actions: address books ===

def action_books(a):
	identity = a.user.identity.id
	return {"data": {"books": books_list(identity)}}

def book_name_input(a):
	name = a.input("name", "").strip()
	if not name:
		a.error.label(400, "errors.missing_book_name")
		return None
	if not mochi.text.valid(name, "name"):
		a.error.label(400, "errors.invalid_book_name")
		return None
	return name

def action_book_create(a):
	identity = a.user.identity.id
	name = book_name_input(a)
	if name == None:
		return
	# The default exists before any other book, so numbering and "default"
	# stay stable however the first request arrives.
	default = book_default(identity)
	id = mochi.entity.create("book", name, "private")
	book_insert(identity, id, mochi.entity.fingerprint(id))
	row = book_get(identity, id)
	return {"data": {"book": book_public(identity, row, default, {})}}

def action_book_rename(a):
	identity = a.user.identity.id
	row = book_get(identity, a.input("book", ""))
	if not row:
		a.error.label(404, "errors.book_not_found")
		return
	name = book_name_input(a)
	if name == None:
		return
	mochi.entity.update(row["id"], name=name)
	book_touch(row["id"])
	return {"data": {}}

def action_book_delete(a):
	identity = a.user.identity.id
	row = book_get(identity, a.input("book", ""))
	if not row:
		a.error.label(404, "errors.book_not_found")
		return
	if row["id"] == book_default(identity):
		a.error.label(400, "errors.book_default")
		return
	book_delete(identity, row)
	return {"data": {}}

# book_delete(identity, row): remove a book and its contacts. A friend contact
# ends its friendship, a pending invite is cancelled, an XMPP contact's
# subscriptions and invites end and a photo is removed, as deleting them singly
# would; the rows and their deletions in the change log go in bulk, with the
# log pruned once, and the roster is read once for all of them.
def book_delete(identity, row):
	contacts = mochi.db.rows("select * from contacts where identity=? and book=? and ( person!='' or photo!='' or card like '%IMPP%' )", identity, row["id"])
	roster = xmpp_roster() if [contact for contact in contacts if "IMPP" in (contact.get("card") or "")] and xmpp_roster_allowed() else None
	for contact in contacts:
		xmpp_release(identity, contact, xmpp_held(contact, roster))
		friend_release(identity, contact)
		photo_delete(contact)
	mochi.db.execute("delete from changes where contact in ( select id from contacts where identity=? and book=? )", identity, row["id"])
	mochi.db.execute("insert into changes ( identity, book, contact, deleted, created ) select identity, book, id, 1, ? from contacts where identity=? and book=?", mochi.time.now(), identity, row["id"])
	mochi.db.execute("delete from contacts where identity=? and book=?", identity, row["id"])
	changes_prune(identity)
	mochi.db.execute("delete from books where id=? and identity=?", row["id"], identity)
	mochi.entity.delete(row["id"])
	devices_sync()

# === Actions: friendship ===

def person_valid(a, person, identity):
	if not person:
		a.error.label(400, "errors.missing_friend_id")
		return False
	if not mochi.text.valid(person, "entity"):
		a.error.label(400, "errors.invalid_friend_id_format")
		return False
	if person == identity:
		a.error.label(400, "errors.cannot_add_yourself")
		return False
	return True

# friend_invite(a, person, name, contact="", book=""): send an invitation, or accept
# one that is already waiting from the same person. The contact row exists
# from the moment of inviting, so the invitation shows in the list; the flag
# turns on when the other side accepts. A contact names an existing card to
# link to the person first, so a card typed in by hand or synced from a
# device becomes the friend instead of gaining a duplicate beside it. A book
# is where a contact the invitation makes goes, the default one otherwise.
def friend_invite(a, person, name, contact="", book=""):
	identity = a.user.identity.id
	if xmpp_person(person):
		return xmpp_invite(a, identity, person, name, a.input("account", ""), invitation=True)
	if not person_valid(a, person, identity):
		return
	if not name:
		a.error.label(400, "errors.missing_friend_name")
		return
	if not mochi.text.valid(name, "line"):
		a.error.label(400, "errors.invalid_friend_name")
		return
	# The book the contact an invite makes goes in: the one being viewed.
	if book and not book_get(identity, book):
		a.error.label(404, "errors.book_not_found")
		return
	row = None
	if contact:
		row = contact_get(identity, contact)
		if not row:
			a.error.label(404, "errors.contact_not_found")
			return
		if row["person"] and row["person"] != person:
			a.error.label(409, "errors.contact_linked")
			return
		other = contact_by_person(identity, person)
		if other and other["id"] != row["id"]:
			a.error.label(409, "errors.person_linked")
			return
	# A friend already: there is nothing to ask. Sent, the invitation would
	# count against the limit and wait as pending, and their acceptance, which
	# answers a friend's invitation, would announce a friendship that never
	# changed.
	friend = contact_by_person(identity, person)
	if friend and friend["friend"] == 1:
		return {"data": {}}
	# One invitation at a time: a second while the first waits would only
	# announce it again.
	if invited(identity, person):
		a.error.label(409, "errors.already_invited")
		return
	mutual = mochi.db.exists("select id from invites where identity=? and id=? and direction='from'", identity, person)
	# An invite is the only friends message that can target a stranger, so it is
	# the one primitive for spraying or probing entity ids; core's send limit is
	# far looser. Accepting one already waiting sends nothing new.
	if not mutual and invites_recent(identity) >= _INVITE_LIMIT:
		a.error.label(429, "errors.too_many_invites")
		return
	# Every refusal is behind us: the card changes only for an invite that goes,
	# and inviting someone the user declined lifts the decline.
	decline_remove(identity, person)
	if row and not row["person"]:
		contact_person_set(row, person, name)
	if mutual:
		# They already invited us - accept it.
		contact_friend_set(identity, person, 1, name, book)
		mochi.message.send({"from": identity, "to": person, "service": "friends", "event": "friend/accept"}, addresses_own())
		invite_remove(identity, person)
		return {"data": {}}
	mochi.message.send({"from": identity, "to": person, "service": "friends", "event": "friend/invite"}, {"name": a.user.identity.name})
	invite_set(identity, person, "to", name)
	mochi.db.execute("insert into sent ( identity, created ) values ( ?, ? )", identity, mochi.time.now())
	contact_link(identity, person, name, book)
	return {"data": {}}

def friend_accept(a, person):
	identity = a.user.identity.id
	if xmpp_person(person):
		i = mochi.db.row("select * from invites where identity=? and id=? and direction='from'", identity, person)
		if not i:
			a.error.label(400, "errors.invitation_not_found")
			return
		return xmpp_invite(a, identity, person, i["name"], i["account"])
	if not person_valid(a, person, identity):
		return
	i = mochi.db.row("select * from invites where identity=? and id=? and direction='from'", identity, person)
	if not i:
		a.error.label(400, "errors.invitation_not_found")
		return
	# Accepting is the user's own choice, as inviting is, and lifts a decline.
	decline_remove(identity, person)
	contact_friend_set(identity, person, 1, i["name"])
	mochi.message.send({"from": identity, "to": person, "service": "friends", "event": "friend/accept"}, addresses_own())
	invite_remove(identity, person)
	return {"data": {}}

def friend_ignore(a, person):
	identity = a.user.identity.id
	if xmpp_person(person):
		return xmpp_end(a, identity, person, "from")
	if not person_valid(a, person, identity):
		return
	# The decline first, so an invitation arriving meanwhile is dropped.
	decline_set(identity, person)
	invite_remove(identity, person, "from")
	return {"data": {}}

# friend_remove(a, person): end a friendship or cancel an outgoing
# invitation. The contact stays.
def friend_remove(a, person):
	identity = a.user.identity.id
	if xmpp_person(person):
		return xmpp_end(a, identity, person, None)
	if not person_valid(a, person, identity):
		return
	row = contact_by_person(identity, person)
	if row and row["friend"] == 1:
		mochi.message.send({"from": identity, "to": person, "service": "friends", "event": "friend/remove"})
	elif mochi.db.exists("select id from invites where identity=? and id=? and direction='to'", identity, person):
		mochi.message.send({"from": identity, "to": person, "service": "friends", "event": "friend/cancel"})
	invite_remove(identity, person)
	if row and row["friend"] == 1:
		contact_friend_set(identity, person, 0)
	return {"data": {}}

def action_friend_invite(a):
	return friend_invite(a, person_input(a), a.input("name", ""), a.input("contact", ""), a.input("book", ""))

def action_friend_accept(a):
	return friend_accept(a, person_input(a))

def action_friend_ignore(a):
	return friend_ignore(a, person_input(a))

def action_friend_remove(a):
	return friend_remove(a, person_input(a))

# action_friend_standing: where the user stands with one Mochi person - their
# contact for them (its id, empty for none), whether that contact is a friend,
# and an invitation either way - so a person's page need not list every
# contact to learn it.
def action_friend_standing(a):
	identity = a.user.identity.id
	person = person_input(a)
	if not person:
		a.error.label(400, "errors.missing_friend_id")
		return
	if not mochi.text.valid(person, "entity"):
		a.error.label(400, "errors.invalid_friend_id_format")
		return
	row = contact_by_person(identity, person)
	return {"data": {
		"contact": row["id"] if row else "",
		"friend": bool(row) and row["friend"] == 1,
		"sent": invited(identity, person),
		"received": mochi.db.exists("select id from invites where identity=? and id=? and direction='from'", identity, person),
	}}

# === P2P events: the friendship handshake ===

# Whether a handshake event was sent by People, rather than by another app
# speaking as the sender.
def genuine(e):
	app = e.header("app")
	return app in _SENDERS or (app != "" and app in development("senders", "").split())

# Whether a handshake event is addressed to the user's person. Core hands an
# event to whichever user owns its `to`, a feed or a wiki of theirs included,
# and a friendship is the person's alone: one sent to another entity of the
# user's would make an invitation nobody can see, a pending cap counted once
# per entity, and under the accept policy a friendship in that entity's name.
def addressed(e):
	return e.user != None and e.user.identity != None and e.header("to") == e.user.identity.id

def event_accept(e):
	if not genuine(e) or not addressed(e):
		return
	identity = e.header("to")
	sender = e.header("from")
	i = mochi.db.row("select * from invites where identity=? and id=? and direction='to'", identity, sender)
	if not i:
		# An acceptance of no invitation here: one cancelled while the
		# acceptance was on its way, the accepter's server holding it while
		# this one was out of reach. The accepter has marked the friendship
		# already, so they are told it was not made, unless it was: a friend
		# here, a repeat or a reply to their own invitation, needs no answer.
		row = contact_by_person(identity, sender)
		if not row or row["friend"] != 1:
			mochi.message.send({"from": identity, "to": sender, "service": "friends", "event": "friend/remove"})
		return
	# They accepted our invitation: the contact made at invite time becomes a friend.
	contact_friend_set(identity, sender, 1, i["name"])
	invite_remove(identity, sender)
	# Their addresses came with the acceptance; ours go back, now they are ours too.
	addresses_store(identity, sender, e.content("addresses"), e.content("version"))
	addresses_give(identity, sender)
	notify("accept/accepted", "", mochi.app.label("notifications.title.friend_request_accepted"), mochi.app.label("notifications.body.accepted_invitation", name=i["name"]), "/people", sender, event=occurrence("accept/accepted"))

def event_invite(e):
	# Incoming friend invite. The user-configurable `invite_policy` preference
	# decides what happens for unsolicited invites; the default is notify, as
	# action_preferences_get and the clients present it. Mutual invites always
	# transition to friends regardless of policy.
	if not genuine(e) or not addressed(e):
		return
	# mochi.text.valid raises on a non-string (it answers False only for None), and
	# a raised error aborts the handler and mails the admin, so a peer sending
	# {"name": 123} loses the invite silently. Test the type first.
	name = e.content("name")
	# display rather than line: the name is rendered to the recipient, and the
	# validator's own length bound is the one the identity name is set under.
	if type(name) != "string" or not mochi.text.valid(name, "display"):
		return

	identity = e.header("to")
	sender = e.header("from")

	# Someone the user declined: dropped unseen, whatever the policy.
	if declined(identity, sender):
		return

	# A friend already: their side has lost the friendship, or the invitation
	# is a repeat. The acceptance goes back so they catch up, and nothing is
	# announced, as nothing has changed here.
	row = contact_by_person(identity, sender)
	if row and row["friend"] == 1:
		mochi.message.send({"from": identity, "to": sender, "service": "friends", "event": "friend/accept"}, addresses_own())
		invite_remove(identity, sender)
		return

	# Mutual invite: always connect, regardless of policy.
	if mochi.db.exists("select id from invites where identity=? and id=? and direction='to'", identity, sender):
		contact_friend_set(identity, sender, 1, name)
		mochi.message.send({"from": identity, "to": sender, "service": "friends", "event": "friend/accept"}, addresses_own())
		invite_remove(identity, sender)
		notify("accept/matched", "", mochi.app.label("notifications.title.new_friend"), mochi.app.label("notifications.body.now_your_friend", name=name), "/people", sender, event=occurrence("accept/matched"))
		return

	policy = e.user.preference.get("invite_policy") or "notify"

	if policy == "reject":
		return

	if policy == "accept" and accepts_allowed(identity):
		# Auto-accept: mirror the mutual path without writing to invites.
		contact_friend_set(identity, sender, 1, name)
		mochi.message.send({"from": identity, "to": sender, "service": "friends", "event": "friend/accept"}, addresses_own())
		notify("accept/matched", "", mochi.app.label("notifications.title.new_friend"), mochi.app.label("notifications.body.now_your_friend", name=name), "/people", sender, event=occurrence("accept/matched"))
		return

	# silent or notify, or accept past its rate: store the pending invite. A
	# sender already pending only refreshes its row and is not announced again
	# - the notification roll-up deduplicates against the last event alone, so
	# a resend after any other sender's invite would otherwise count and push
	# again. A new sender past the ceiling is dropped; the mutual and accept
	# branches above are the only paths past it.
	pending = mochi.db.exists("select id from invites where identity=? and id=? and direction='from'", identity, sender)
	if not pending and invites_pending(identity) >= _INVITE_PENDING_MAXIMUM:
		return
	invite_set(identity, sender, "from", name)

	if policy != "silent" and not pending:
		notify("invite/received", "", mochi.app.label("notifications.title.friend_invitation"), mochi.app.label("notifications.body.invited_you", name=name), "/people/invitations", sender, event=occurrence("invite/received"))

def event_cancel(e):
	if not genuine(e) or not addressed(e):
		return
	# Remove the invitation from the recipient's side
	invite_remove(e.header("to"), e.header("from"), "from")

def event_remove(e):
	if not genuine(e) or not addressed(e):
		return
	# The remote friend removed us: the contact stays, the friendship ends.
	identity = e.header("to")
	sender = e.header("from")
	row = contact_by_person(identity, sender)
	if row and row["friend"] == 1:
		contact_friend_set(identity, sender, 0)
	invite_remove(identity, sender)

def event_accounts(e):
	if not genuine(e) or not addressed(e):
		return
	# A friend's addresses as their profile now shows them.
	addresses_store(e.header("to"), e.header("from"), e.content("addresses"), e.content("version"))

# === A friend's addresses on other networks ===
# Each friend's XMPP and Matrix addresses as their profile shows them, kept on
# their contact (addresses), so chat takes their messages and invitations and
# core puts them on the roster without asking their server during delivery.
# A person gives theirs with each friend/accept they send and in friend/accounts,
# when a friendship forms and whenever what their profile shows changes. Only
# what the profile shows goes: the copy is what anyone can read there. Each
# carries a version, a time-ordered id made as the profile was read, and the
# copy keeps the newest: a send that failed and is retried can arrive after a
# later one. The column holds {"addresses": [...], "version": ...}.

# Most addresses a friend's copy keeps.
_ADDRESSES_MAXIMUM = 16

def address_network(network, value):
	"""An address on XMPP or Matrix in the form address_key compares, or None."""
	if network == "xmpp":
		address = xmpp_address(value)
		return "xmpp:" + address if address else None
	if network == "matrix":
		address = address_key(value)
		if address.startswith("@") and address.find(":") > 1 and not address.endswith(":") and " " not in address and "/" not in address and len(address) <= 500:
			return address
	return None

def addresses_own():
	"""The user's XMPP and Matrix addresses that their profile shows, as a
	friend is told them: with the version they stand at."""
	out = []
	for acc in mochi.account.profile() or []:
		address = address_network(acc.get("type"), acc.get("identifier"))
		if address and address not in out:
			out.append(address)
	return {"addresses": out, "version": mochi.uid()}

def addresses_clean(value):
	"""A friend's addresses as their server gave them, each one it could be,
	or None for a value that is no list. A list in an event arrives as a
	tuple."""
	if type(value) not in ("list", "tuple"):
		return None
	out = []
	for entry in value[:_ADDRESSES_MAXIMUM]:
		if type(entry) != "string":
			continue
		address = address_network("xmpp" if entry.lower().startswith("xmpp:") else "matrix", entry)
		if address and address not in out:
			out.append(address)
	return out

def addresses_kept(row):
	"""What a contact keeps of a friend's addresses: {addresses, version}."""
	value = json.decode(row["addresses"]) if row.get("addresses") else None
	return value if type(value) == "dict" else {"addresses": [], "version": ""}

def addresses_of(row):
	"""The addresses kept on a contact, a friend's."""
	return addresses_kept(row)["addresses"]

def addresses_store(identity, person, value, version):
	"""Keep a friend's addresses as they gave them, unless what is kept is as
	new. Only a friend's are kept, and a value that is no list, or one with
	no version, leaves what is."""
	addresses = addresses_clean(value)
	if addresses == None or type(version) != "string" or not version or len(version) > 64 or not identity or not person:
		return
	row = mochi.db.row("select id, addresses from contacts where identity=? and person=? and friend=1", identity, person)
	if not row or addresses_kept(row)["version"] >= version:
		return
	mochi.db.execute("update contacts set addresses=? where id=?", json.encode({"addresses": addresses, "version": version}), row["id"])
	# Core builds the XMPP roster from the friends' addresses, and refreshes it
	# when told the contacts changed.
	devices_sync()

def addresses_give(identity, person):
	"""Give a new friend the user's addresses, where the profile shows any."""
	own = addresses_own()
	if own["addresses"]:
		mochi.message.send({"from": identity, "to": person, "service": "friends", "event": "friend/accounts"}, own)

def function_profile_accounts(context, identity):
	"""Tell each of the user's friends the XMPP and Matrix addresses their
	profile now shows, as core asks once what it shows has changed."""
	if not identity:
		return
	own = addresses_own()
	for row in mochi.db.rows("select person from contacts where identity=? and friend=1 and person!=''", identity):
		if not xmpp_person(row["person"]):
			mochi.message.send({"from": identity, "to": row["person"], "service": "friends", "event": "friend/accounts"}, own)

# === Services: the friends view of contacts ===
# Consumers (chat, chess, go, words) pass these rows straight to their own
# frontends, so the shape is a contract: id is the person entity id.

def function_get(context, identity, id):
	if not identity:
		return None
	row = mochi.db.row("select * from contacts where identity=? and person=? and friend=1", identity, id)
	return friend_projection(row) if row else None

def function_list(context, identity):
	if not identity:
		return []
	return [friend_projection(row) for row in mochi.db.rows("select * from contacts where identity=? and friend=1 order by person", identity)]

# Service function for friends count (used by chat app for cross-app link)
def function_count(context, identity):
	if not identity:
		return 0
	row = mochi.db.row("select count(*) as count from contacts where identity=? and friend=1", identity)
	return row["count"] if row else 0

# === CardDAV ===
# Core serves the carddav/*path route with its DAV engine and calls these as
# the server for the authenticated identity (core/server/dav.go). A collection
# is a book named by its slug, an object a contact named by its slug, and a
# card travels as the property list stored in the card column. Cards written
# here keep every property a client sent, photos and UID included; only the
# server's own X-MOCHI properties are regenerated on every read.

# dav_collection(row, default) -> dict: a book as the engine lists it. version
# is the change token a client compares before it lists the contacts
# (getctag): the book's own id with its count of changes, since a book deleted
# and made again under its slug counts from nothing.
def dav_collection(row, default):
	return {"slug": row["slug"], "name": mochi.entity.name(row["id"]) or "", "description": "", "readonly": False, "version": row["id"] + "-" + str(row["version"]), "default": row["id"] == default}

# dav_caller(context) -> bool: the call came from the server's DAV engine. The
# engine passes _server in the context; an app calling through the service
# cannot, so these functions are the engine's and nothing else's.
def dav_caller(context):
	return type(context) == "dict" and context.get("_server") == True

def function_dav_collections(context, identity, collection=None):
	if not dav_caller(context) or not identity:
		return []
	default = book_default(identity)
	if collection != None:
		row = book_by_slug(identity, collection)
		return [dav_collection(row, default)] if row else []
	return [dav_collection(row, default) for row in mochi.db.rows("select * from books where identity=? order by created, id", identity)]

def function_dav_collection_create(context, identity, collection, name="", description=""):
	if not dav_caller(context):
		return {"error": "forbidden"}
	if not identity or not slug_valid(collection):
		return {"error": "invalid"}
	if book_by_slug(identity, collection):
		return {"error": "exists"}
	book_default(identity)
	label = name.strip() if type(name) == "string" else ""
	if not label or not mochi.text.valid(label, "name"):
		label = collection
	id = mochi.entity.create("book", label, "private")
	# Two MKCOLs for one slug at once both pass the check above. The unique
	# index decides; the loser drops the entity it made and answers as a
	# sequential duplicate would, rather than failing on the constraint.
	book_insert(identity, id, collection, ignore=True)
	row = book_by_slug(identity, collection)
	if row["id"] != id:
		mochi.entity.delete(id)
		return {"error": "exists"}
	return {"slug": collection}

def function_dav_collection_delete(context, identity, collection):
	if not dav_caller(context):
		return {"error": "forbidden"}
	row = book_by_slug(identity, collection) if identity else None
	if not row:
		return {"error": "not_found"}
	if row["id"] == book_default(identity):
		return {"error": "forbidden"}
	book_delete(identity, row)
	return {}

# dav_object(row) -> dict: a contact as the engine serves it. A card that
# never had an FN, a person contact linked by an invite, is named by the
# user's label or the directory; UID is the client's when it wrote one, the
# contact id otherwise.
def dav_object(row):
	card = [p for p in card_decode(row["card"]) if type(p) == "dict" and p.get("name") not in _RESERVED]
	names = [p.get("name") for p in card]
	if "FN" not in names:
		card.append({"name": "FN", "params": {}, "value": row["name"] or row["directory"] or row["id"]})
	if "UID" not in names:
		card.append({"name": "UID", "params": {}, "value": row["id"]})
	if row["person"]:
		card.append({"name": "X-MOCHI-PERSON", "params": {}, "value": row["person"]})
		if row["friend"] == 1:
			card.append({"name": "X-MOCHI-FRIEND", "params": {}, "value": "1"})
	return {"name": row["slug"], "etag": row["etag"], "updated": row["updated"], "card": card_photo(row, card)}

# function_dav_objects(context, identity, collection, names?, data, offset?,
# limit?): the contacts of a book, or the ones named. Without data only names,
# etags and times travel - an ordinary listing - and no card is read.
def function_dav_objects(context, identity, collection, names=None, start=None, finish=None, data=True, offset=None, limit=None):
	if not dav_caller(context):
		return {"error": "forbidden"}
	book = book_by_slug(identity, collection) if identity else None
	if not book:
		return {"error": "not_found"}
	if not data:
		rows = mochi.db.rows("select slug, etag, updated from contacts where identity=? and book=? order by created, id", identity, book["id"])
		return [{"name": row["slug"], "etag": row["etag"], "updated": row["updated"]} for row in rows]
	if names != None:
		wanted = [n for n in names if slug_valid(n)]
		rows = []
		for i in range(0, len(wanted), 200):
			chunk = wanted[i:i + 200]
			rows.extend(mochi.db.rows("select * from contacts where identity=? and book=? and slug in (" + ", ".join(["?"] * len(chunk)) + ")", [identity, book["id"]] + chunk))
	elif offset != None:
		rows = mochi.db.rows("select * from contacts where identity=? and book=? order by created, id limit ? offset ?", identity, book["id"], limit or 100, offset)
	else:
		rows = contacts_rows(identity, book["id"])
	contacts_refresh(identity, rows)
	return [dav_object(row) for row in rows]

# dav_card_clean(card) -> list or None: a client's property list in stored
# form, the server-owned properties dropped. Values are taken as the parser
# gave them; the encoder escapes on the way out. Lists arrive from core as
# tuples, so both are accepted.
def dav_card_clean(card):
	if type(card) not in ("list", "tuple") or len(card) > _DAV_PROPERTIES_MAXIMUM:
		return None
	out = []
	for p in card:
		if type(p) != "dict":
			return None
		name = p.get("name")
		if not property_name_valid(name):
			return None
		if name in _RESERVED:
			continue
		value = p.get("value", "")
		if type(value) != "string":
			return None
		params = p.get("params", {})
		if params == None:
			params = {}
		if type(params) != "dict":
			return None
		clean = {}
		for key in sorted(params.keys()):
			if not property_name_valid(key):
				return None
			values = params[key]
			if type(values) == "string":
				values = [values]
			if type(values) not in ("list", "tuple"):
				return None
			kept = []
			for v in values:
				if type(v) != "string" or len(v) > _PARAMETER_MAXIMUM:
					return None
				kept.append(v)
			clean[key] = kept
		entry = {"name": name, "params": clean, "value": value}
		group = p.get("group", "")
		if group:
			if type(group) != "string" or not property_name_valid(group.upper()):
				return None
			entry["group"] = group
		out.append(entry)
	return out

# function_dav_put(context, identity, collection, name, card, match, absent):
# create or replace the object at name. match is the etag the stored object
# must carry ("" for none, "*" for "must exist"); absent says it must not exist
# yet. A person contact keeps its person and friend columns whatever the card
# says, and the user's label follows FN.
def function_dav_put(context, identity, collection, name, card, match="", absent=False):
	if not dav_caller(context):
		return {"error": "forbidden"}
	book = book_by_slug(identity, collection) if identity else None
	if not book:
		return {"error": "not_found"}
	if not slug_valid(name):
		return {"error": "invalid"}
	clean = dav_card_clean(card)
	if clean == None:
		return {"error": "invalid"}
	row = contact_by_slug(identity, book["id"], name)
	# Measured as it is stored: the friend's photo the card was served with is
	# dropped (below), and need not fit beside the client's own properties.
	if len(card_encode(card_unphoto(clean, row.get("photo", "") if row else "")[0])) > _DAV_CARD_MAXIMUM:
		return {"error": "too_large"}
	if absent and row:
		return {"error": "conflict"}
	if match == "*" and not row:
		return {"error": "conflict"}
	if match and match != "*" and (not row or row["etag"] != match):
		return {"error": "conflict"}
	label = card_name(clean)
	if not label and not row:
		return {"error": "invalid"}
	# A write that named a version goes only over that version, and one that
	# named none, or only that there is one, over whatever card is there, the
	# last writer winning, while the columns its etag is read from stand as
	# read. Another write at the same name landing between the look above and
	# this one, a create, a delete, or a change to those columns, fails the
	# precondition a write named, a version or that there is none, which is
	# refused as one meeting it there; a write that named none goes over what
	# the other left, once, as it would have had it come second.
	for attempt in range(2):
		if attempt > 0:
			if absent or (match and match != "*"):
				return {"error": "conflict"}
			row = contact_by_slug(identity, book["id"], name)
			if not row and match == "*":
				return {"error": "conflict"}
		if not row:
			if not label:
				return {"error": "invalid"}
			inserted = contact_insert(identity, book["id"], "", 0, label, "", clean, name)
			if inserted:
				return {"name": name, "etag": inserted["etag"], "updated": inserted["updated"]}
			continue
		named = label or row["name"]
		# The friend's photo this server added to the card it served comes back
		# with the client's next change, and is not the client's to keep.
		written = card_unphoto(clean, row.get("photo", ""))[0]
		etag = contact_etag(written, row["person"], row["friend"], row.get("photo", ""), named, row["directory"])
		now = mochi.time.now()
		if match and match != "*":
			guard = " and etag=?"
			values = [row["etag"]]
		else:
			guard = " and person=? and friend=? and photo=? and directory=?"
			values = [row["person"], row["friend"], row.get("photo", ""), row["directory"]]
			# A card naming no label keeps the one read: a rename since is
			# not written back over.
			if not label:
				guard += " and name=?"
				values.append(row["name"])
		# Still at this address: a contact moved to another book since is
		# that book's, and the write goes to what is here now.
		guard += " and book=? and slug=?"
		values += [row["book"], row["slug"]]
		if mochi.db.execute("update contacts set name=?, card=?, etag=?, updated=? where id=? and identity=?" + guard,
			named, card_encode(written), etag, now, row["id"], identity, *values):
			book_touch(book["id"], row["id"])
			return {"name": name, "etag": etag, "updated": now}
	return {"error": "conflict"}

# function_dav_delete: remove the object at name. match and absent are the
# request's If-Match and If-None-Match, as for dav/put: a device holding a
# stale copy must not delete what another device has just changed, and a
# friend's card takes the friendship with it.
def function_dav_delete(context, identity, collection, name, match="", absent=False):
	if not dav_caller(context):
		return {"error": "forbidden"}
	book = book_by_slug(identity, collection) if identity else None
	if not book:
		return {"error": "not_found"}
	row = contact_by_slug(identity, book["id"], name)
	if not row:
		return {"error": "not_found"}
	if absent or (match and match != "*" and match != row["etag"]):
		return {"error": "conflict"}
	# Deleted only while still at the version the client's If-Match named;
	# one gone meanwhile fails If-Match: * too.
	if not contact_delete(identity, row, match if match != "*" else ""):
		return {"error": "conflict" if match else "not_found"}
	return {}

# === Sync ===
# What a sync client that is not a DAV client needs: the change log since a
# cursor, and several contacts in one request.

def action_contacts_changes(a):
	identity = a.user.identity.id
	since = a.input("since", "0") or "0"
	if not decimal(since) or len(since) > 18:
		a.error.label(400, "errors.invalid_since")
		return
	since = int(since)
	latest = mochi.db.row("select max(id) as id from changes")
	version = latest["id"] if latest and latest["id"] else 0
	# The newest change the log has ever counted: a pruning removes rows, and
	# records how far (pruned), but never lowers this.
	pruned = mochi.db.row("select max(change) as change from pruned")
	highest = max(version, pruned["change"] if pruned and pruned["change"] else 0)
	# reset: changed lists every contact there is, and anything the client
	# holds that is not in it is gone. Always so for a first sync; also when
	# the cursor predates deletions the log has since forgotten, and when it is
	# past any change the log has counted: the database was restored from a
	# copy older than the client's last sync, and the changes made since count
	# up again from below the cursor, where the client would never see them.
	floor = mochi.db.row("select change from pruned where identity=?", identity)
	if since == 0 or (floor and since < floor["change"]) or since > highest:
		return {"data": {"version": highest, "reset": True, "changed": [row["id"] for row in contacts_rows(identity)], "deleted": []}}
	changed = []
	deleted = []
	for row in mochi.db.rows("select contact, deleted from changes where identity=? and id>? order by id", identity, since):
		if row["deleted"] == 1:
			deleted.append(row["contact"])
		else:
			changed.append(row["contact"])
	return {"data": {"version": max(version, since), "reset": False, "changed": changed, "deleted": deleted}}

# The most one batch answers, in bytes of its contacts as JSON: what the DAV
# engine holds one answer to (dav_retained_maximum). A card stored over
# CardDAV may be 512 KB and a friend's photo adds its base64, so 500 of them
# built hundreds of megabytes in the handler. A test on a development server
# sets another as "contacts/batch" (mochi.development.value).
_BATCH_MAXIMUM = 67108864

# action_contacts_batch: the contacts named, in full, until they fill
# _BATCH_MAXIMUM; the ids from there on are answered as remaining, for the
# client to ask again. The first is always answered, so every contact can be
# fetched. An id this server does not hold before the cut is left out.
def action_contacts_batch(a):
	identity = a.user.identity.id
	body = body_json(a)
	ids = body.get("contacts") if body else None
	if type(ids) != "list" or len(ids) > 500:
		a.error.label(400, "errors.invalid_request")
		return
	out = []
	remaining = []
	size = 0
	maximum = development("contacts/batch", _BATCH_MAXIMUM)
	for id in ids:
		if remaining:
			if type(id) == "string":
				remaining.append(id)
			continue
		row = contact_get(identity, id) if type(id) == "string" else None
		if not row:
			continue
		contact = contact_full(row)
		length = len(json.encode(contact))
		if out and size + length > maximum:
			remaining.append(id)
			continue
		size += length
		out.append(contact)
	return {"data": {"contacts": out, "remaining": remaining}}

# === Actions: device tokens ===
# The credential a CardDAV client holds: a token with the dav scope, bound to
# the carddav route so it can drive nothing else, never expiring because it is
# bound, one per device and revocable alone.

def token_name_input(a):
	name = a.input("name", "").strip()
	if not name:
		a.error.label(400, "errors.name_is_required")
		return None
	if length(name) > 100:
		a.error.label(400, "errors.token_name_is_too_long_max_100_characters")
		return None
	return name

def action_token_create(a):
	name = token_name_input(a)
	if name == None:
		return
	token = mochi.token.create(name, ["dav"], 0, "carddav/*path", "")
	if not token:
		a.error.label(500, "errors.failed_to_create_token")
		return
	# The engine ignores the username; the account's address is what a
	# client asks for and what the user expects to type.
	return {"data": {"token": token, "username": a.user.username}}

def action_token_list(a):
	# Every device credential the user holds, whichever app minted it: one
	# password serves contacts and calendars, so both apps list the same
	# devices.
	# The username rides along so the connect dialog can show it before any
	# device is created.
	return {"data": {"tokens": mochi.token.list("dav") or [], "username": a.user.username}}

def action_token_delete(a):
	hash = a.input("hash", "").strip()
	if not hash or len(hash) > 128:
		a.error.label(400, "errors.invalid_token_hash")
		return
	return {"data": {"ok": mochi.token.delete(hash)}}

# === Service: contacts ===
# The whole address book for an app holding contacts/read; the friends service
# above answers only the friends among them.

def function_contacts_list(context, identity):
	if not identity:
		return []
	return [contact_public(row) for row in contacts_rows(identity)]

def function_contacts_get(context, identity, contact):
	row = contact_get(identity, contact) if identity else None
	return contact_full(row) if row else None

# function_contacts_birthdays(context, identity, contacts=None) -> list: every
# contact with a BDAY, as {id, name, month, day, year} with year 0 when the
# card gives none. The forms vCard allows: 19850412, 1985-04-12, --0412,
# --04-12, each with an optional time after T. contacts, a list of contact
# ids, reads those alone, as the calendars app asks for a page of its
# birthdays calendar at a time; a caller that predates it names none.
def function_contacts_birthdays(context, identity, contacts=None):
	if not identity:
		return []
	if contacts == None:
		rows = contacts_rows(identity)
	else:
		wanted = [c for c in contacts if type(c) == "string" and c] if type(contacts) in ("list", "tuple") else []
		rows = []
		for i in range(0, len(wanted), 200):
			chunk = wanted[i:i + 200]
			rows.extend(mochi.db.rows("select * from contacts where identity=? and id in (" + ", ".join(["?"] * len(chunk)) + ")", identity, *chunk))
	out = []
	for row in rows:
		for p in card_decode(row["card"]):
			if type(p) != "dict" or p.get("name") != "BDAY":
				continue
			date = birthday_parse(p.get("value", ""))
			if date:
				out.append({"id": row["id"], "name": row["name"] or row["directory"], "year": date[0], "month": date[1], "day": date[2]})
			break
	return out

# function_books_versions(context, identity) -> list: each address book's
# change token, as CardDAV answers it, without reading a card. Every write to
# a contact moves its book's token, so the list moves whenever anything
# derived from the contacts may have, contacts/birthdays included. Contacts
# from before address books are moved into the default book first, as their
# changes would otherwise move no token.
def function_books_versions(context, identity):
	if not identity:
		return []
	if mochi.db.exists("select id from contacts where identity=? and book=''", identity):
		book_default(identity)
	return [row["id"] + "-" + str(row["version"]) for row in mochi.db.rows("select id, version from books where identity=? order by created, id", identity)]

# The networks a SOCIALPROFILE may name, by SERVICE-TYPE, and the network
# Mochi's lookup knows each as. Earlier versions wrote Fediverse.
HANDLE_NETWORKS = {"activitypub": "fediverse", "fediverse": "fediverse", "mastodon": "fediverse", "bluesky": "bluesky"}

# How many handles one call to the handles service looks up on the networks
# on a core without mochi.account.known: each lookup waits on the handle's
# host, so a book synced from a phone, some of its hosts slow or gone, held
# the caller past its time limit.
_HANDLE_LOOKUPS = 20

def function_handles(context, identity):
	"""The contacts with a handle on another network: each contact's id and
	name, the handle, its network, and the person as the network shows them
	where the lookup answers (id, avatar, page), for feeds to offer as people
	to follow. The person comes from what the lookup cache holds, never
	waiting on a network: a handle it does not hold yet is looked up in the
	background, and the next call shows them."""
	if not identity:
		return []
	known = hasattr(mochi.account, "known")
	lookups = 0
	out = []
	for row in contacts_rows(identity):
		for p in card_decode(row["card"]):
			if type(p) != "dict" or p.get("name") != "SOCIALPROFILE":
				continue
			handle = str(p.get("value", "") or "").strip()
			network = handle_network(p)
			if not handle or not network:
				continue
			entry = {"contact": row["id"], "name": row["name"] or row["directory"], "handle": handle, "network": network}
			found = None
			if known:
				found = mochi.account.known(handle)
			elif lookups < _HANDLE_LOOKUPS:
				lookups += 1
				found = mochi.account.resolve(handle)
			if found:
				entry["id"] = found.get("id", "")
				entry["avatar"] = found.get("avatar", "")
				entry["page"] = found.get("url", "")
				entry["address"] = found.get("address", "")
				entry["person"] = found.get("name", "")
			out.append(entry)
	return out

def handle_network(p):
	"""The network a SOCIALPROFILE names, from its SERVICE-TYPE or the handle's
	own shape: a fediverse handle has an @ in it, a Bluesky one is a domain."""
	params = p.get("params") if type(p.get("params")) == "dict" else {}
	for key in params:
		if key.upper() == "SERVICE-TYPE":
			for value in (params[key] if type(params[key]) == "list" else [params[key]]):
				network = HANDLE_NETWORKS.get(str(value).lower(), "")
				if network:
					return network
	handle = str(p.get("value", "") or "")
	if "@" in handle:
		return "fediverse"
	if "." in handle and " " not in handle and not handle.startswith("http"):
		return "bluesky"
	return ""

def birthday_parse(value):
	if type(value) != "string":
		return None
	text = value.split("T")[0].strip()
	year = 0
	if text.startswith("--"):
		text = text[2:].replace("-", "")
		if len(text) != 4 or not decimal(text):
			return None
		month, day = int(text[:2]), int(text[2:])
	else:
		text = text.replace("-", "")
		if len(text) != 8 or not decimal(text):
			return None
		year, month, day = int(text[:4]), int(text[4:6]), int(text[6:])
	if month < 1 or month > 12 or day < 1 or day > 31:
		return None
	return (year, month, day)

def function_contacts_search(context, identity, search):
	if not identity or type(search) != "string" or not search.strip():
		return []
	needle = search.strip().lower()
	return [contact_public(row) for row in contacts_rows(identity) if needle in row["name"].lower() or needle in row["directory"].lower()]

# === Contacts on XMPP (the federation plan, phase 25) ===
#
# A contact's XMPP address is invited and accepted as a friend is, through the
# user's hosted XMPP account: inviting asks to see their presence and lets
# them see the user's, accepting approves their request and asks back.
# Core's engine keeps the subscriptions and tells this app of each change
# through xmpp/roster; a request waits among the invitations, under the
# user's invitation policy, and a contact on XMPP gets a contact here with
# their address. Friends with an XMPP address are on the roster too, which
# core asks through xmpp/friends.

def xmpp_person(person):
	"""Whether an invitation's person is an address on XMPP."""
	return type(person) == "string" and person.startswith("xmpp:")

def xmpp_address(value):
	"""An XMPP address as a contact's card or a request writes it, bare and
	lowercased: name@host, or None."""
	value = str(value or "").strip()
	if value.lower().startswith("xmpp:"):
		value = value[5:]
	value = value.split("?")[0].split("/")[0].lower()
	if value.count("@") != 1 or value.startswith("@") or value.endswith("@") or " " in value or len(value) > 500:
		return None
	return value

def xmpp_roster():
	"""The user's hosted XMPP accounts and their contacts there."""
	return mochi.account.roster.list() or {"accounts": [], "items": []}

def xmpp_account_for(roster, account, address):
	"""The account an XMPP invitation goes through: the one named, else the
	one the address is already a contact of, else the user's first."""
	ids = [str(acc["id"]) for acc in roster.get("accounts", [])]
	if account:
		return account if account in ids else None
	for item in roster.get("items", []):
		if item.get("address") == address and str(item.get("account", "")) in ids:
			return str(item["account"])
	return ids[0] if ids else None

def xmpp_invite(a, identity, person, name, account, invitation=False):
	"""Invite an XMPP address, or accept its request: the account asks to
	see their presence and approves theirs. A new invitation is refused
	while the account's own request to them waits, one at a time."""
	address = xmpp_address(person)
	if not address:
		a.error.label(400, "errors.invalid_friend_id_format")
		return
	roster = xmpp_roster()
	account = xmpp_account_for(roster, account, address)
	if not account:
		a.error.label(400, "errors.no_xmpp_account")
		return
	if invitation:
		for item in roster.get("items", []):
			if item.get("address") == address and str(item.get("account", "")) == account and item.get("ask") and not item.get("pending"):
				a.error.label(409, "errors.already_invited")
				return
	name = str(name or "").strip()
	if name and not mochi.text.valid(name, "line"):
		a.error.label(400, "errors.invalid_friend_name")
		return
	decline_remove(identity, "xmpp:" + address)
	mochi.account.roster.add(account, address, name=name)
	invite_remove(identity, "xmpp:" + address, "from")
	invite_set(identity, "xmpp:" + address, "to", name or address, account)
	contact_xmpp_link(identity, address, name or address)
	return {"data": {}}

def xmpp_end(a, identity, person, direction):
	"""End what the user has with an XMPP address: a request declined, an
	invitation withdrawn, or the contact on XMPP removed."""
	address = xmpp_address(person)
	if not address:
		a.error.label(400, "errors.invalid_friend_id_format")
		return
	account = a.input("account", "")
	# A decline first, so a request arriving meanwhile is refused.
	if direction == "from":
		decline_set(identity, "xmpp:" + address)
	roster = xmpp_roster()
	for item in roster.get("items", []):
		if item.get("address") == address and (not account or str(item.get("account", "")) == account):
			mochi.account.roster.remove(str(item["account"]), address)
	invite_remove(identity, "xmpp:" + address, direction)
	return {"data": {}}

def xmpp_held(row, roster=None):
	"""What the user's hosted XMPP accounts hold of a contact: the contact's
	XMPP addresses, and the accounts' entries for them, from roster where the
	caller has read it. Without the user's leave to read and change the
	roster, the app holds none of its entries: a contact going then leaves
	the roster as it is, rather than being refused a delete the user cannot
	grant from a contacts client."""
	if "IMPP" not in (row.get("card") or ""):
		return ([], [])
	addresses = [xmpp_address(p.get("value")) for p in card_decode(row["card"]) if type(p) == "dict" and str(p.get("name", "")).upper() == "IMPP" and str(p.get("value", "")).lower().startswith("xmpp:")]
	addresses = [address for address in addresses if address]
	if not addresses:
		return ([], [])
	if not xmpp_roster_allowed():
		return (addresses, [])
	return (addresses, [item for item in (roster or xmpp_roster()).get("items", []) if item.get("address") in addresses])

def xmpp_roster_allowed():
	"""Whether the user lets the app read and change their XMPP roster."""
	return mochi.permission.check("roster/read") and mochi.permission.check("roster/write")

def xmpp_release(identity, row, held=None):
	"""End the XMPP subscriptions of a contact that is going, held when the
	caller has read it (xmpp_held)."""
	addresses, items = held or xmpp_held(row)
	for item in items:
		mochi.account.roster.remove(str(item["account"]), item["address"])
	for address in addresses:
		invite_remove(identity, "xmpp:" + address)

def contact_xmpp_link(identity, address, name):
	"""The contact with an XMPP address on their card, made in the default
	book where there is none."""
	found = contacts_addresses(identity).get(address_key("xmpp:" + address))
	if found:
		return contact_get(identity, found)
	card = [{"name": "FN", "params": {}, "value": name}, {"name": "IMPP", "params": {}, "value": "xmpp:" + address}]
	row = contact_insert(identity, book_default(identity), "", 0, name, "", card)
	devices_sync()
	return row

def contact_xmpp(row):
	"""How a contact stands on XMPP: for each of their XMPP addresses and each
	of the user's hosted XMPP accounts, {account, identifier, address,
	subscription, ask, pending}."""
	if "IMPP" not in (row.get("card") or ""):
		return []
	addresses = []
	for p in card_decode(row["card"]):
		if type(p) == "dict" and str(p.get("name", "")).upper() == "IMPP" and str(p.get("value", "")).lower().startswith("xmpp:"):
			address = xmpp_address(p.get("value"))
			if address and address not in addresses:
				addresses.append(address)
	if not addresses:
		return []
	roster = xmpp_roster()
	items = {}
	for item in roster.get("items", []):
		items[str(item.get("account", "")) + " " + str(item.get("address", ""))] = item
	out = []
	for acc in roster.get("accounts", []):
		for address in addresses:
			item = items.get(str(acc["id"]) + " " + address) or {}
			out.append({"account": acc["id"], "identifier": acc.get("address", ""), "address": address, "subscription": item.get("subscription", "none"), "ask": item.get("ask") == True, "pending": item.get("pending") == True})
	return out

def function_xmpp_roster(context, identity, account, address, name="", subscription="none", ask=False, pending=False, event=""):
	"""A contact on XMPP as core's engine now has it, and what just happened:
	a request waits among the invitations under the user's invitation
	policy, the user's own waits among those sent, and a contact either way
	has a contact here with their address."""
	address = xmpp_address(address)
	if not identity or not address:
		return None
	id = "xmpp:" + address
	label = str(name or "").strip()
	if not label or not mochi.text.valid(label, "display"):
		label = address
	policy = mochi.user.preference.get("invite_policy") or "notify"
	# The user's own request, from People or any of their XMPP clients, is
	# them inviting this person, which lifts a decline. A request from
	# someone the user has asked, or already sees, answers the user's own, so
	# neither a decline nor the policy refuses it: refusing removes the
	# contact, which would end the user's own subscription too.
	if ask:
		decline_remove(identity, id)
	if pending and not ask and subscription not in ("to", "both"):
		if declined(identity, id) or (event == "invite" and policy == "reject"):
			mochi.account.roster.remove(account, address)
			invite_remove(identity, id)
			return None
	if pending and event == "invite" and policy == "accept" and accepts_allowed(identity):
		mochi.account.roster.add(account, address, name=label)
		contact_xmpp_link(identity, address, label)
		notify("accept/matched", "", mochi.app.label("notifications.title.xmpp_contact"), mochi.app.label("notifications.body.xmpp_contact", name=label), "/people", id, event=occurrence("accept/matched"))
		return None
	if pending:
		fresh = not mochi.db.exists("select id from invites where identity=? and id=? and direction='from'", identity, id)
		if fresh and invites_pending(identity) >= _INVITE_PENDING_MAXIMUM:
			return None
		invite_set(identity, id, "from", label, account)
		# The accept policy past its rate waits as notify does.
		if fresh and event == "invite" and policy in ("notify", "accept"):
			notify("invite/received", "", mochi.app.label("notifications.title.xmpp_invitation"), mochi.app.label("notifications.body.xmpp_invited", name=label), "/people/invitations", id, event=occurrence("invite/received"))
	else:
		invite_remove(identity, id, "from")
	if ask:
		invite_set(identity, id, "to", label, account)
	else:
		invite_remove(identity, id, "to")
	if subscription != "none" or ask:
		contact_xmpp_link(identity, address, label)
	if event == "accept":
		notify("accept/accepted", "", mochi.app.label("notifications.title.xmpp_accepted"), mochi.app.label("notifications.body.xmpp_accepted", name=label), "/people", id, event=occurrence("accept/accepted"))
	return None

def function_xmpp_friends(context, identity):
	"""The user's friends with the XMPP addresses their contact cards give,
	for core to put on the roster: each {person, name, addresses}. Core
	finds a friend's account on this server where the card gives none."""
	if not identity:
		return []
	out = []
	for row in mochi.db.rows("select * from contacts where identity=? and friend=1 and person!=''", identity):
		addresses = []
		if "IMPP" in (row.get("card") or ""):
			for p in card_decode(row["card"]):
				if type(p) == "dict" and str(p.get("name", "")).upper() == "IMPP":
					address = xmpp_address(p.get("value")) if str(p.get("value", "")).lower().startswith("xmpp:") else None
					if address and address not in addresses:
						addresses.append(address)
		for key in addresses_of(row):
			if key.startswith("xmpp:") and key[len("xmpp:"):] not in addresses:
				addresses.append(key[len("xmpp:"):])
		out.append({"person": row["person"], "name": row["name"] or row["directory"], "addresses": ["xmpp:" + address for address in addresses]})
	return out
