"""Reservation proposals awaiting the owner's approval (Phase 2).

A proposal is user data, not cache: it survives schema rebuilds. Status moves
pending -> executed | rejected | expired; a failed approval attempt (conflict,
changed target, recorder asleep) leaves it pending so the owner can retry
after fixing the cause, until the 24h expiry.
"""
from __future__ import annotations

import json
import secrets
from datetime import datetime, timedelta

PROPOSAL_TTL = timedelta(hours=24)

_COLUMNS = ("id", "kind", "status", "payload", "payload_hash", "conflict_report", "target_snapshot",
            "warnings", "created_at", "expires_at", "decided_by", "decided_at", "result")


def _row_out(row) -> dict:
    d = dict(row)
    for key in ("payload", "conflict_report", "target_snapshot", "warnings", "result"):
        d[key] = json.loads(d[key]) if d[key] else None
    return d


class ProposalsMixin:
    def create_proposal(self, kind: str, payload: dict, payload_hash: str, conflict_report: dict | None,
                        target_snapshot: dict | None, warnings: list[str], now: datetime,
                        tv_registration_id: str | None = None) -> dict:
        pid = "p_" + secrets.token_hex(8)
        with self._lock, self.db:
            self.db.execute(
                "INSERT INTO proposals (id, kind, status, payload, payload_hash, conflict_report,"
                " target_snapshot, warnings, created_at, expires_at, tv_registration_id)"
                " VALUES (?, ?, 'pending', ?, ?, ?, ?, ?, ?, ?, ?)",
                (pid, kind, json.dumps(payload, ensure_ascii=False), payload_hash,
                 json.dumps(conflict_report, ensure_ascii=False) if conflict_report is not None else None,
                 json.dumps(target_snapshot, ensure_ascii=False) if target_snapshot is not None else None,
                 json.dumps(warnings, ensure_ascii=False),
                 now.isoformat(), (now + PROPOSAL_TTL).isoformat(), tv_registration_id))
        return self.get_proposal(pid, now)

    def get_proposal(self, pid: str, now: datetime) -> dict | None:
        self._expire_proposals(now)
        row = self.db.execute("SELECT * FROM proposals WHERE id=?", (pid,)).fetchone()
        return _row_out(row) if row else None

    def list_proposals(self, now: datetime, limit: int = 50) -> list[dict]:
        self._expire_proposals(now)
        rows = self.db.execute(
            "SELECT * FROM proposals ORDER BY (status='pending') DESC, created_at DESC LIMIT ?",
            (limit,)).fetchall()
        return [_row_out(r) for r in rows]

    def _expire_proposals(self, now: datetime) -> None:
        with self._lock, self.db:
            self.db.execute(
                "UPDATE proposals SET status='expired' WHERE status='pending' AND expires_at <= ?",
                (now.isoformat(),))

    def decide_proposal(self, pid: str, status: str, decided_by: str, now: datetime,
                        result: dict | None = None) -> dict | None:
        """Move a pending proposal to a decided status exactly once. Returns the row, or None when
        it was no longer pending (double approval, expiry) — the caller answers 409."""
        with self._lock, self.db:
            cur = self.db.execute(
                "UPDATE proposals SET status=?, decided_by=?, decided_at=?, result=?"
                " WHERE id=? AND status='pending'",
                (status, decided_by, now.isoformat(),
                 json.dumps(result, ensure_ascii=False) if result is not None else None, pid))
            if cur.rowcount == 0:
                return None
        return self.get_proposal(pid, now)

    def claim_proposal(self, pid: str, now: datetime) -> dict | None:
        """Atomically reserve a pending proposal for execution, preventing concurrent decisions."""
        with self._lock, self.db:
            cur = self.db.execute(
                "UPDATE proposals SET status='approving' WHERE id=? AND status='pending' AND expires_at > ?",
                (pid, now.isoformat()))
            if cur.rowcount == 0:
                return None
        return self.get_proposal(pid, now)

    def release_proposal(self, pid: str) -> None:
        """Return a failed approval attempt to pending so it can be retried."""
        with self._lock, self.db:
            self.db.execute("UPDATE proposals SET status='pending' WHERE id=? AND status='approving'", (pid,))

    def finish_proposal(self, pid: str, decided_by: str, now: datetime, result: dict) -> dict | None:
        """Commit a successful execution after its atomic claim."""
        with self._lock, self.db:
            cur = self.db.execute(
                "UPDATE proposals SET status='executed', decided_by=?, decided_at=?, result=?"
                " WHERE id=? AND status='approving'",
                (decided_by, now.isoformat(), json.dumps(result, ensure_ascii=False), pid))
            if cur.rowcount == 0:
                return None
        return self.get_proposal(pid, now)

    def note_proposal_attempt(self, pid: str, conflict_report: dict | None, result: dict) -> None:
        """Record why an approval attempt did not execute, keeping its claim until released."""
        with self._lock, self.db:
            self.db.execute(
                "UPDATE proposals SET conflict_report=COALESCE(?, conflict_report), result=?"
                " WHERE id=? AND status='approving'",
                (json.dumps(conflict_report, ensure_ascii=False) if conflict_report is not None else None,
                 json.dumps(result, ensure_ascii=False), pid))

    def bind_tv_proposal(self, pid: str, tv_registration_id: str) -> None:
        """Bind an unbound TV create to the registration approving its first attempt."""
        with self._lock, self.db:
            cur = self.db.execute(
                "UPDATE proposals SET tv_registration_id=? WHERE id=? AND status='approving'"
                " AND tv_registration_id IS NULL",
                (tv_registration_id, pid))
            if cur.rowcount != 1:
                raise RuntimeError("television proposal registration binding could not be recorded")
