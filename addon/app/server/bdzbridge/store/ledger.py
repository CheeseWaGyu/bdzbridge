"""The ledger of reservations Muse itself inserted (owner's decision, 2026-12-21).

Muse may propose editing or deleting only reservations it inserted through an
approved create proposal; every other reservation is view-only to it. The
ledger is the durable record of which those are: user data, not cache, so it
survives schema rebuilds like the proposals table, and it is cleared when a
different recorder takes the old one's place (`forget_recorder`), where its
ids would mean nothing.

A ledger entry is keyed by the recorder's reservation id and carries an
identity snapshot (title, start, broadcasting, service_id, event_id) from
when Muse last saw the reservation as its own. Matching a current reservation
against the ledger verifies identity as well as id, because the recorder
renumbers the reservations its automatic recording made (all at once), so an
id can come to stand for a different reservation, and Muse's own can move to
a new id:

- Id matches and identity agrees: Muse's. For a programme-tracking
  reservation (event_id present) identity agreement is broadcasting +
  service_id + event_id; title and start may drift when the broadcast moves,
  and the recorder follows it. For a time-based reservation (no event_id)
  broadcasting + service_id + title + start must all agree. This fails closed
  if a time-based reservation was edited outside Muse, rather than mistaking
  a reused id that happens to retain only one field for Muse's reservation.
- Id matches but identity materially differs (a different programme now
  holds the id): not Muse's. The entry stays available to match its own
  reservation under a new id.
- Id is unknown but the full identity (title and start included) matches
  exactly one ledger entry and exactly one current reservation: Muse's,
  renumbered. Anything ambiguous fails closed (not Muse's). A reservation
  someone else made for the very same programme after Muse's was removed
  outside a proposal is indistinguishable from a renumbering and counts as
  Muse's; that is the accepted cost of following renumbered ids.

Identity dicts here are the serialized reservation shape
(`reservation_out(...).model_dump(mode="json")`), of which only the identity
fields are read.
"""
from __future__ import annotations

import json
from datetime import datetime

from ..recorder.epg import JST

_BACKFILL_KEY = "muse_ledger_backfilled"
_IDENTITY_FIELDS = ("title", "start", "broadcasting", "service_id", "event_id")


def _norm_start(value) -> str:
    """An identity start as one canonical string, from a datetime or an ISO string."""
    dt = value if isinstance(value, datetime) else datetime.fromisoformat(str(value))
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=JST)
    return dt.astimezone(JST).isoformat()


def identity_of(reservation: dict) -> dict:
    """The identity snapshot of a serialized reservation."""
    return {"id": reservation["id"], "title": reservation["title"], "start": _norm_start(reservation["start"]),
            "broadcasting": reservation["broadcasting"], "service_id": reservation["service_id"],
            "event_id": reservation.get("event_id")}


def _identity_agrees(entry: dict, identity: dict, *, full: bool) -> bool:
    """Whether a ledger entry and a current identity are the same reservation.

    `full` demands title and start too (used when the id does not corroborate);
    otherwise a programme-tracking reservation may have drifted in title/start.
    """
    if (entry["broadcasting"], entry["service_id"], entry["event_id"]) != \
            (identity["broadcasting"], identity["service_id"], identity["event_id"]):
        return False
    if full:
        return entry["title"] == identity["title"] and entry["start"] == identity["start"]
    if identity["event_id"] is None:
        return entry["title"] == identity["title"] and entry["start"] == identity["start"]
    return True


class LedgerMixin:
    # --- backfill ---
    def backfill_muse_ledger(self) -> None:
        """Seed the ledger once from executed proposals, replayed in decision order.

        Idempotent: a meta flag makes it a one-time migration, so a reservation
        later removed from the ledger (an executed delete, a recorder swap) is
        never resurrected from the proposal history. Replay itself is also
        convergent — creates add, updates refresh only an entry that exists
        (a pre-ledger update of someone else's reservation must not adopt it),
        deletes remove — so even a lost flag replays to the same ledger.
        """
        if self.get_meta(_BACKFILL_KEY):
            return
        rows = self.db.execute(
            "SELECT id, kind, payload, result, decided_at, created_at FROM proposals"
            " WHERE status='executed' ORDER BY COALESCE(decided_at, created_at), created_at, id").fetchall()
        with self._lock, self.db:
            for row in rows:
                try:
                    self._backfill_row(row)
                except (KeyError, TypeError, ValueError):
                    continue  # a malformed historical result must not keep the store from opening
            self.db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES (?, '1')", (_BACKFILL_KEY,))

    def _backfill_row(self, row) -> None:
        result = json.loads(row["result"]) if row["result"] else {}
        at = row["decided_at"] or row["created_at"]
        if row["kind"] == "create" and (res := result.get("reservation")):
            self._ledger_insert(identity_of(res), row["id"], at)
        elif row["kind"] == "update" and (res := result.get("reservation")):
            # refresh only: the id an update executed against is its payload's,
            # and only an entry already Muse's may be refreshed
            payload = json.loads(row["payload"]) if row["payload"] else {}
            old_id = payload.get("reservation_id") or res["id"]
            if self._ledger_entry(old_id) is not None:
                self._ledger_rekey(old_id, identity_of(res), at)
        elif row["kind"] == "delete":
            gone = result.get("deleted_reservation") or {}
            payload = json.loads(row["payload"]) if row["payload"] else {}
            self.db.execute("DELETE FROM muse_reservations WHERE reservation_id=?",
                            (gone.get("id") or payload.get("reservation_id"),))

    # --- entries ---
    def _ledger_entry(self, reservation_id: str) -> dict | None:
        row = self.db.execute("SELECT * FROM muse_reservations WHERE reservation_id=?",
                              (reservation_id,)).fetchone()
        return dict(row) if row else None

    def muse_ledger_entries(self) -> list[dict]:
        return [dict(r) for r in self.db.execute("SELECT * FROM muse_reservations ORDER BY reservation_id")]

    def _ledger_insert(self, identity: dict, proposal_id: str | None, at: str) -> None:
        self.db.execute(
            "INSERT OR REPLACE INTO muse_reservations"
            " (reservation_id, title, start, broadcasting, service_id, event_id,"
            "  source_proposal_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (identity["id"], identity["title"], identity["start"], identity["broadcasting"],
             identity["service_id"], identity["event_id"], proposal_id, at, at))

    def _ledger_rekey(self, old_id: str, identity: dict, at: str) -> None:
        """Move/refresh an entry to a reservation's current id and identity, keeping its origin."""
        old = self._ledger_entry(old_id)
        self.db.execute("DELETE FROM muse_reservations WHERE reservation_id=?", (old_id,))
        self._ledger_insert(identity, old["source_proposal_id"] if old else None,
                            old["created_at"] if old else at)
        self.db.execute("UPDATE muse_reservations SET updated_at=? WHERE reservation_id=?",
                        (at, identity["id"]))

    def muse_ledger_add(self, reservation: dict, proposal_id: str | None, now: datetime) -> None:
        """Record a reservation Muse just inserted (an executed create)."""
        with self._lock, self.db:
            self._ledger_insert(identity_of(reservation), proposal_id, now.isoformat())

    def muse_ledger_refresh(self, entry_id: str, reservation: dict, now: datetime) -> None:
        """Refresh an entry after an executed update, re-keying if the id had been renumbered."""
        with self._lock, self.db:
            self._ledger_rekey(entry_id, identity_of(reservation), now.isoformat())

    def muse_ledger_remove(self, entry_id: str) -> None:
        """Drop an entry after an executed delete. `entry_id` is the ledger key,
        which may differ from the deleted reservation's current id if it was renumbered."""
        with self._lock, self.db:
            self.db.execute("DELETE FROM muse_reservations WHERE reservation_id=?", (entry_id,))

    # --- matching ---
    def muse_owned(self, reservations: list[dict]) -> dict[str, dict]:
        """Which of these serialized reservations are Muse's: current id -> ledger entry.

        The whole current list is needed so a renumbered reservation is claimed
        only when its identity is unambiguous on both sides.
        """
        entries = {e["reservation_id"]: e for e in self.muse_ledger_entries()}
        identities = [identity_of(r) for r in reservations]
        owned: dict[str, dict] = {}
        claimed: set[str] = set()
        for identity in identities:
            entry = entries.get(identity["id"])
            if entry is not None and _identity_agrees(entry, identity, full=False):
                owned[identity["id"]] = entry
                claimed.add(entry["reservation_id"])
        for identity in identities:
            if identity["id"] in owned:
                continue
            matches = [e for e in entries.values()
                       if e["reservation_id"] not in claimed and _identity_agrees(e, identity, full=True)]
            rivals = [i for i in identities if i["id"] not in owned
                      and all(i[f] == identity[f] for f in _IDENTITY_FIELDS)]
            if len(matches) == 1 and len(rivals) == 1:
                owned[identity["id"]] = matches[0]
                claimed.add(matches[0]["reservation_id"])
        return owned

    def muse_owns(self, reservation: dict) -> bool:
        """Single-reservation ownership by id + identity only. Without the current
        list a renumbered id cannot be claimed unambiguously, so this fails closed;
        list-shaped callers use `muse_owned` instead."""
        entry = self._ledger_entry(reservation["id"])
        return entry is not None and _identity_agrees(entry, identity_of(reservation), full=False)
