"""The ledger of television reservations Muse itself inserted (owner's decision, 2026-12-21).

The television counterpart of ``ledger.py``, in its own table
(``muse_tv_reservations``) so the two devices' ids never mix: Muse may propose
editing or deleting only TV reservations it inserted through an approved
``tv_create`` proposal; every other reservation on the television is view-only
to it, and recordings are view-only altogether. Like the recorder ledger this
is user data, not cache: it survives schema rebuilds, and a recorder swap
(``forget_recorder``) does not clear it. There is no backfill: no TV create
could execute before this ledger existed, so it starts empty.

An entry is keyed by the television's schedule id and carries the identity of
the row as last read back (uri, eventId, title, start). Matching is stricter
than the recorder's, because a television id has not been seen to renumber and
upstream never follows a row by programme alone (``TVScheduleRow.isStill`` /
``tvTarget``: a row picked by programme can be another reservation of it, the
weekly one beside the single one):

- The id must match a ledger entry, and that id must appear exactly once in
  the current list. A duplicated id is ambiguous -- which row a delete would
  take is not known -- so neither row is Muse's.
- The row must still be the same reservation by the television's own values
  (``isStill``): same uri, same eventId (gained or lost counts as changed),
  and for a reservation made by its times (no eventId) the same start. A
  programme-tracking row may have drifted in start and title as the broadcast
  moved; a by-times row must also keep its title, as the recorder ledger
  demands of its time-based rows (strict title+start).
- No id-less adoption: a row whose id is unknown is never Muse's, however
  exactly its programme matches an entry. If the television ever renumbers,
  Muse's reservations become view-only until the owner deletes them on the
  set itself -- failing closed, by design.

Identity dicts here are serialized TV reservation rows
(``TVReservation.model_dump(mode="json")``), of which only the identity
fields are read.
"""
from __future__ import annotations

from datetime import datetime

from ..recorder.epg import JST


def _norm_start(value) -> str:
    dt = value if isinstance(value, datetime) else datetime.fromisoformat(str(value))
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=JST)
    return dt.astimezone(JST).isoformat()


def tv_identity_of(row: dict) -> dict:
    """The identity snapshot of a serialized TV reservation row."""
    return {"id": row["id"], "uri": row["uri"],
            "event_id": str(row["event_id"]) if row.get("event_id") is not None else None,
            "title": row.get("title"), "start": _norm_start(row["start"])}


def _tv_agrees(entry: dict, identity: dict) -> bool:
    """Whether a ledger entry and a current row (same id) are the same reservation."""
    if entry["uri"] != identity["uri"] or entry["event_id"] != identity["event_id"]:
        return False
    if identity["event_id"] is None:
        return entry["title"] == identity["title"] and entry["start"] == identity["start"]
    return True


class TVLedgerMixin:
    def muse_tv_ledger_entry(self, reservation_id: str) -> dict | None:
        row = self.db.execute("SELECT * FROM muse_tv_reservations WHERE reservation_id=?",
                              (reservation_id,)).fetchone()
        return dict(row) if row else None

    def muse_tv_ledger_entries(self) -> list[dict]:
        return [dict(r) for r in self.db.execute(
            "SELECT * FROM muse_tv_reservations ORDER BY reservation_id")]

    def _tv_ledger_insert(self, identity: dict, proposal_id: str | None, at: str,
                          tv_registration_id: str,
                          created_at: str | None = None) -> None:
        if not tv_registration_id:
            raise ValueError("television reservation requires a registration binding")
        self.db.execute(
            "INSERT OR REPLACE INTO muse_tv_reservations"
            " (reservation_id, uri, event_id, title, start, source_proposal_id, created_at, updated_at,"
            " tv_registration_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (identity["id"], identity["uri"], identity["event_id"], identity["title"],
             identity["start"], proposal_id, created_at or at, at, tv_registration_id))

    def muse_tv_ledger_add(self, row: dict, proposal_id: str | None, now: datetime,
                           tv_registration_id: str) -> None:
        """Record a TV reservation Muse just inserted (an executed tv_create)."""
        with self._lock, self.db:
            self._tv_ledger_insert(tv_identity_of(row), proposal_id, now.isoformat(), tv_registration_id)

    def muse_tv_ledger_refresh(self, entry_id: str, row: dict, now: datetime,
                               tv_registration_id: str) -> None:
        """Refresh an entry after an executed tv_update, keeping its origin."""
        with self._lock, self.db:
            old = self.muse_tv_ledger_entry(entry_id)
            if old is None or old["tv_registration_id"] != tv_registration_id:
                raise ValueError("television reservation ledger registration changed")
            if entry_id != row["id"]:
                self.db.execute("DELETE FROM muse_tv_reservations WHERE reservation_id=?", (entry_id,))
            self._tv_ledger_insert(tv_identity_of(row),
                                   old["source_proposal_id"], now.isoformat(), tv_registration_id,
                                   created_at=old["created_at"])

    def muse_tv_ledger_remove(self, entry_id: str, tv_registration_id: str) -> None:
        """Drop an entry after an executed tv_delete."""
        with self._lock, self.db:
            self.db.execute("DELETE FROM muse_tv_reservations WHERE reservation_id=? AND tv_registration_id=?",
                            (entry_id, tv_registration_id))

    def muse_tv_owned(self, rows: list[dict], tv_registration_id: str | None) -> dict[str, dict]:
        """Which of these serialized TV rows are Muse's: current id -> ledger entry.

        The whole current list is needed so a duplicated id claims neither row.
        """
        if tv_registration_id is None:
            return {}
        entries = {e["reservation_id"]: e for e in self.muse_tv_ledger_entries()}
        counts: dict[str, int] = {}
        for row in rows:
            counts[row["id"]] = counts.get(row["id"], 0) + 1
        owned: dict[str, dict] = {}
        for row in rows:
            entry = entries.get(row["id"])
            if entry is not None and counts[row["id"]] == 1 \
                    and entry["tv_registration_id"] == tv_registration_id \
                    and _tv_agrees(entry, tv_identity_of(row)):
                owned[row["id"]] = entry
        return owned
