"""The Muse reservation ledger: backfill from executed proposals, identity
matching (including recorder renumbering), and durability."""
from __future__ import annotations

import json
import sqlite3
from datetime import datetime

from bdzbridge.recorder.epg import JST
from bdzbridge.store import Store

NOW = datetime(2026, 9, 14, 4, 30, tzinfo=JST)


def res(rid="0x1", title="サンプルニュース", start="2026-09-14T05:00:00+09:00",
        broadcasting="td", service_id=1024, event_id=14792):
    return {"id": rid, "title": title, "start": start, "broadcasting": broadcasting,
            "service_id": service_id, "event_id": event_id}


def _pre_ledger_db(path):
    """A database as it was before the ledger existed: proposals, no ledger, no flag."""
    db = sqlite3.connect(path)
    db.executescript("""
        CREATE TABLE proposals (
          id TEXT PRIMARY KEY, kind TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending',
          payload TEXT NOT NULL, payload_hash TEXT NOT NULL, conflict_report TEXT, target_snapshot TEXT,
          warnings TEXT, created_at TEXT NOT NULL, expires_at TEXT NOT NULL,
          decided_by TEXT, decided_at TEXT, result TEXT);
    """)
    rows = [
        # Muse created 0x1, then an approved update retitled it
        ("p_1", "create", "executed", {}, {"reservation": res("0x1")}, "2026-09-10T10:00:00+09:00"),
        ("p_2", "update", "executed", {"reservation_id": "0x1"},
         {"reservation": res("0x1", title="サンプルニュース（改）")}, "2026-09-11T10:00:00+09:00"),
        # a pre-rule update of someone else's reservation must not adopt it
        ("p_3", "update", "executed", {"reservation_id": "0x2"},
         {"reservation": res("0x2", event_id=14793)}, "2026-09-11T11:00:00+09:00"),
        # Muse created 0x3 and later deleted it by proposal: gone from the ledger
        ("p_4", "create", "executed", {}, {"reservation": res("0x3", event_id=14794)},
         "2026-09-12T10:00:00+09:00"),
        ("p_5", "delete", "executed", {"reservation_id": "0x3"},
         {"deleted_reservation": res("0x3", event_id=14794)}, "2026-09-12T11:00:00+09:00"),
        # never executed: no ledger entry
        ("p_6", "create", "pending", {}, None, None),
        ("p_7", "create", "rejected", {}, {"reason": "不要"}, "2026-09-12T12:00:00+09:00"),
        # a malformed historical result is skipped, not fatal
        ("p_8", "create", "executed", {}, {"reservation": {"id": "0xbad"}}, "2026-09-12T13:00:00+09:00"),
    ]
    for pid, kind, status, payload, result, decided in rows:
        db.execute("INSERT INTO proposals VALUES (?, ?, ?, ?, 'h', NULL, NULL, '[]', ?, ?, 'owner', ?, ?)",
                   (pid, kind, status, json.dumps(payload), "2026-09-10T09:00:00+09:00",
                    "2026-09-13T09:00:00+09:00", decided,
                    json.dumps(result) if result is not None else None))
    db.commit()
    db.close()


def test_backfill_from_executed_proposals(tmp_path):
    path = str(tmp_path / "s.sqlite3")
    _pre_ledger_db(path)
    store = Store(path)
    entries = store.muse_ledger_entries()
    assert [e["reservation_id"] for e in entries] == ["0x1"]
    assert entries[0]["title"] == "サンプルニュース（改）"  # refreshed by the executed update
    assert entries[0]["source_proposal_id"] == "p_1"
    assert entries[0]["event_id"] == 14792 and entries[0]["broadcasting"] == "td"
    # idempotent on reopen, and a removal is not resurrected from history
    assert Store(path).muse_ledger_entries() == entries
    store.muse_ledger_remove("0x1")
    assert Store(path).muse_ledger_entries() == []


def test_ledger_survives_schema_rebuild_and_forget_clears_it(tmp_path):
    path = str(tmp_path / "s.sqlite3")
    _pre_ledger_db(path)
    store = Store(path)
    store.set_meta("schema_version", "0")  # force the cache rebuild on next open
    assert [e["reservation_id"] for e in Store(path).muse_ledger_entries()] == ["0x1"]
    # a different recorder: ids mean nothing there, and history must not reseed
    store.forget_recorder()
    assert store.muse_ledger_entries() == []
    assert Store(path).muse_ledger_entries() == []


def test_ledger_add_refresh_remove(tmp_path):
    store = Store(str(tmp_path / "s.sqlite3"))
    store.muse_ledger_add(res("0x1"), "p_x", NOW)
    assert [e["reservation_id"] for e in store.muse_ledger_entries()] == ["0x1"]
    # refresh re-keys a renumbered id and updates identity, keeping the origin
    store.muse_ledger_refresh("0x1", res("0x9", title="新しい題"), NOW)
    entries = store.muse_ledger_entries()
    assert [(e["reservation_id"], e["title"], e["source_proposal_id"]) for e in entries] == \
        [("0x9", "新しい題", "p_x")]
    store.muse_ledger_remove("0x9")
    assert store.muse_ledger_entries() == []


def _store_with(tmp_path, *reservations):
    store = Store(str(tmp_path / "s.sqlite3"))
    for r in reservations:
        store.muse_ledger_add(r, None, NOW)
    return store


def test_matching_by_id_verifies_identity(tmp_path):
    store = _store_with(tmp_path, res("0x1"))
    # programme-tracking: title/start may drift with the broadcast
    drifted = res("0x1", title="サンプルニュース（延長）", start="2026-09-14T05:30:00+09:00")
    assert set(store.muse_owned([drifted])) == {"0x1"}
    # the id was reused by a different programme: not Muse's
    reused = res("0x1", title="別の番組", event_id=99999)
    assert store.muse_owned([reused]) == {}
    assert store.muse_owns(reused) is False
    # ...and the entry can still claim its own reservation under a new id
    assert set(store.muse_owned([reused, res("0x7")])) == {"0x7"}


def test_matching_renumbered_id_must_be_unambiguous(tmp_path):
    store = _store_with(tmp_path, res("0x1"))
    assert set(store.muse_owned([res("0x7")])) == {"0x7"}  # unique identity match
    # two current reservations with that identity: neither is claimed
    assert store.muse_owned([res("0x7"), res("0x8")]) == {}
    # single-reservation check cannot follow a renumbering
    assert store.muse_owns(res("0x7")) is False
    assert store.muse_owns(res("0x1")) is True


def test_matching_two_entries_same_identity_is_ambiguous(tmp_path):
    store = _store_with(tmp_path, res("0x1"), res("0x2"))  # same programme inserted twice
    assert set(store.muse_owned([res("0x1"), res("0x2")])) == {"0x1", "0x2"}  # ids corroborate
    assert store.muse_owned([res("0x7")]) == {}  # a renumbered one cannot be told apart


def test_matching_time_based_reservation(tmp_path):
    own = res("0x1", title="手動予約", event_id=None)
    store = _store_with(tmp_path, own)
    # Without an event id, every identity field must agree; fail closed if the
    # recorder reused the id or an external edit makes ownership ambiguous.
    assert store.muse_owned([res("0x1", title="手動予約（改）", event_id=None)]) == {}
    assert store.muse_owned(
        [res("0x1", title="手動予約", start="2026-09-14T06:00:00+09:00", event_id=None)]) == {}
    stranger = res("0x1", title="他人の予約", start="2026-09-14T06:00:00+09:00", event_id=None)
    assert store.muse_owned([stranger]) == {}
    # renumbered time-based needs the full identity
    assert set(store.muse_owned([res("0x7", title="手動予約", event_id=None)])) == {"0x7"}
    assert store.muse_owned([res("0x7", title="手動予約（改）", event_id=None)]) == {}
