"""Capability probe: what a television says it speaks, safe to paste in chat.

Ported from upstream TVCapabilities.swift. A method list alone does not say whether
a version answers or what its rows are made of (a set was seen to list
getScheduleList 1.0 and answer it with error 7), so where a registration is held
the reads this module makes are also tried, in each version it may send them in.
Reads alone: nothing is made, changed or lit, and nothing of what the rows say is
in the report -- only field names with their types, row counts, the *forms* of
start times and uris (digits masked, parameter values dropped), and the values of
fields that take only a few short words, sanitised. No programme title, station
name, MAC address, cookie, client id or configured TV address can appear.
"""
from __future__ import annotations

import re
from typing import Any

from . import models as M
from .client import (
    RECORDINGS_PAGE,
    RECORDINGS_SOURCE,
    SCHEDULE_ROWS,
    ScalarTVClient,
    TVError,
    TVHttpError,
    TVNotRegistered,
    TVRpcError,
    TVTransportError,
    TVUnreadable,
    recording_row,
    reservation_row,
)

SERVICES_ASKED = ["system", "recording", "avContent", "accessControl"]

# Fields whose values are said, distinct, in a trial: those that take only a few words.
_FIELDS_OF_FEW_VALUES = ["type", "repeatType", "overlapStatus", "recordingStatus", "quality", "mounted"]

_WORD = re.compile(r"^[A-Za-z0-9_.\-]{1,24}$")
_PHRASE = re.compile(r"^[A-Za-z0-9 _.\-:]{1,40}$")


def _word(value: Any) -> str:
    """A short plain word as it came, ``…`` otherwise: nothing a person wrote is shown."""
    if not isinstance(value, str):
        return "…"
    if not value:
        return "(空)"
    return value if _WORD.match(value) else "…"


def _phrase(message: str) -> str:
    return message if _PHRASE.match(message) else "…"


def _hidden(text: str) -> str:
    return re.sub(r"…+", "…", text)


def _time_form(text: str) -> str:
    """2026-11-01T21:00:00+0900 -> 9999-99-99T99:99:99+9999."""
    return _hidden("".join("9" if c.isdigit() else (c if c.isascii() else "…") for c in text[:40]))


def _uri_form(uri: str) -> str:
    """tv:isdbt?trip&srvName -- scheme, masked path, parameter names, never values."""
    head, sep, query = uri.partition("?")
    masked = "".join("9" if c.isdigit() else (c if c.isascii() and (c.isalnum() or c in ":/._-") else "…")
                     for c in head[:40])
    if not sep:
        return _hidden(masked)
    names = [_word(part.split("=", 1)[0]) for part in query.split("&") if part]
    return _hidden(masked) + "?" + "&".join(names)


def _type_name(value: Any) -> str:
    if isinstance(value, bool):
        return "bool"
    if isinstance(value, int):
        return "int"
    if isinstance(value, float):
        return "double"
    if isinstance(value, str):
        return "string"
    if isinstance(value, list):
        return "list"
    if isinstance(value, dict):
        return "object"
    return "null"


def _collect(fields: dict, prefix: str, into: dict[str, set[str]]) -> None:
    for key, value in fields.items():
        path = prefix + _word(key)
        if isinstance(value, dict):
            if value:
                _collect(value, path + ".", into)
            else:
                into.setdefault(path, set()).add("{}")
        elif isinstance(value, list):
            if not value:
                into.setdefault(path, set()).add("[]")
            for item in value:
                if isinstance(item, dict):
                    _collect(item, path + "[].", into)
                else:
                    into.setdefault(path + "[]", set()).add(_type_name(item))
        else:
            into.setdefault(path, set()).add(_type_name(value))


def _fields(rows: list[dict]) -> list[str]:
    """Each field with the type its value came as, nested by path; a field not every
    row has says how many do, and one of several types says each."""
    seen: dict[str, tuple[set[str], int]] = {}
    for row in rows:
        in_row: dict[str, set[str]] = {}
        _collect(row, "", in_row)
        for path, types in in_row.items():
            known_types, count = seen.get(path, (set(), 0))
            seen[path] = (known_types | types, count + 1)
    return [f"{path}:{'|'.join(sorted(types))}" + (f" ({count}/{len(rows)})" if count < len(rows) else "")
            for path, (types, count) in sorted(seen.items())]


def _forms(rows: list[dict]) -> list[str]:
    def distinct(values: list[str]) -> list[str]:
        return sorted(set(values))[:5]

    forms = []
    starts = distinct([_time_form(r["startDateTime"]) for r in rows
                       if isinstance(r.get("startDateTime"), str)])
    forms += [f"startDateTime: {form}" for form in starts]
    uris = distinct([_uri_form(r["uri"]) for r in rows if isinstance(r.get("uri"), str)])
    if uris:
        forms.append("uri: " + ", ".join(uris))
    for field in _FIELDS_OF_FEW_VALUES:
        values = distinct([_word(r[field]) for r in rows if isinstance(r.get(field), str)])
        if values:
            forms.append(f"{field}: " + ", ".join(values))
    return forms


def _failure(error: Exception) -> str:
    if isinstance(error, TVRpcError):
        return f"エラー {error.code}" + (f"（{_phrase(error.message)}）" if error.message else "")
    if isinstance(error, TVHttpError):
        return f"HTTP {error.status}"
    if isinstance(error, TVUnreadable):
        return "応答を読み取れませんでした"
    if isinstance(error, TVNotRegistered):
        return "登録がありません"
    if isinstance(error, TVTransportError):
        return "テレビが答えませんでした"
    return "読めませんでした"


def _shape(value: Any) -> str:
    if isinstance(value, list):
        return "[" + (_shape(value[0]) if value else "") + "]"
    if isinstance(value, dict):
        return "{" + ",".join(sorted(_word(k) for k in value)) + "}"
    return _type_name(value)


async def _trial(client: ScalarTVClient, label: str, service: str, method: str, version: str,
                 params: dict, takes) -> tuple[M.TVTrial, bool]:
    """One read with the registration; (trial, answered). Silence ends the trials:
    the rest would only wait as long again."""
    trial = M.TVTrial(label=label)
    try:
        result = await client.registered_result(service, method, version, [params])
    except TVError as e:
        trial.failure = _failure(e)
        return trial, not isinstance(e, TVTransportError)
    rows = result[0] if isinstance(result, list) and result else None
    if not isinstance(rows, list):
        trial.failure = f"行の一覧ではない応答でした: {_shape(result)}"
        return trial, True
    objects = [r for r in rows if isinstance(r, dict)]
    trial.rows = len(rows)
    trial.taken = sum(1 for r in objects if takes(r))
    trial.fields = _fields(objects)
    trial.forms = _forms(objects)
    return trial, True


async def _trials(client: ScalarTVClient) -> list[M.TVTrial]:
    """The reads this module makes, each in every version it may send it in, first
    page only. (Upstream also tries station lists and a conflict question; the
    conflict question's rows are reservations, so it stays out of a report that
    must carry no titles.)"""
    plan = [
        ("getStorageList 1.1", "system", "getStorageList", "1.1", {"uri": RECORDINGS_SOURCE},
         lambda r: isinstance(r.get("mounted"), str)),
        ("getStorageList 1.0", "system", "getStorageList", "1.0", {"uri": RECORDINGS_SOURCE},
         lambda r: isinstance(r.get("mounted"), str)),
        ("getScheduleList 1.1", "recording", "getScheduleList", "1.1",
         {"stIdx": 0, "cnt": SCHEDULE_ROWS},
         lambda r: reservation_row(r, listed_by_times=False) is not None),
        ("getScheduleList 1.0", "recording", "getScheduleList", "1.0",
         {"stIdx": 0, "cnt": SCHEDULE_ROWS},
         lambda r: reservation_row(r, listed_by_times=True) is not None),
    ]
    for version in ("1.5", "1.2", "1.0"):
        key = "uri" if version == "1.5" else "source"
        plan.append((f"getContentList {version}（録画）", "avContent", "getContentList", version,
                     {key: RECORDINGS_SOURCE, "stIdx": 0, "cnt": RECORDINGS_PAGE},
                     lambda r: recording_row(r) is not None))
    trials = []
    for label, service, method, version, params, takes in plan:
        trial, answered = await _trial(client, label, service, method, version, params, takes)
        trials.append(trial)
        if not answered:
            trials.append(M.TVTrial(label="ここで止めました", failure="テレビが答えないため"))
            break
    return trials


async def probe(client: ScalarTVClient, *, registered: bool) -> M.TVCapabilities:
    """The whole report. Each part is read on its own: one that cannot be read says
    why, and the rest are still read. Trials run only with a registration."""
    model = interface_version = None
    try:
        interface = await client.interface()
        model = _word(interface["model"]) if interface["model"] else None
        interface_version = _word(interface["interface_version"]) if interface["interface_version"] else None
    except TVError:
        pass

    async def said(read, render) -> str:
        try:
            return render(await read())
        except TVError as e:
            return f"読めませんでした（{_failure(e)}）"

    power = await said(client.power_status, _word)
    recording = await said(client.recording_status, _word)
    wake = await said(client.wake_on_lan_present, lambda present: "present" if present else "absent")

    services = []
    for name in SERVICES_ASKED:
        try:
            versions_result = await client.call(name, "getVersions", "1.0")
            versions = versions_result[0] if isinstance(versions_result, list) and versions_result \
                and isinstance(versions_result[0], list) else []
            listed = await client.whole(name, "getMethodTypes", "1.0", [""])
            rows = listed.get("results") or listed.get("result") or []
            methods = [M.TVMethod(name=_word(row[0]), version=_word(row[3]),
                                  parameters=[_word(p) for p in row[1]] if isinstance(row[1], list) else [],
                                  results=[_word(p) for p in row[2]] if isinstance(row[2], list) else [])
                       for row in rows
                       if isinstance(row, list) and len(row) >= 4
                       and isinstance(row[0], str) and isinstance(row[3], str)]
            services.append(M.TVServiceCapabilities(
                name=name, versions=[_word(v) for v in versions if isinstance(v, str)], methods=methods))
        except TVError as e:
            services.append(M.TVServiceCapabilities(name=name, failure=_failure(e)))

    return M.TVCapabilities(
        registered=registered, model=model, interface_version=interface_version,
        power=power, recording_status=recording, wake_on_lan=wake, services=services,
        trials=await _trials(client) if registered else None)
