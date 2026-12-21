"""Phase B: the Sony BRAVIA television (KJ-49X8500C) through its Scalar Web API.

Registration (actRegister PIN pairing, Ingress-session only), a capability probe
that is safe to paste in chat, and read-only reservations / recordings / storage.
Recordings are view-only by the owner's decision: no delete or protection write
exists in this package, and none should be added here.

Wiring for the coordinator (app.py / add-on config, not done in this phase):

    from pathlib import Path
    from .tv import TVService, make_router
    tv_service = TVService(data_dir=Path(settings.db_path).parent)  # /data in the add-on
    app.include_router(make_router(tv_service))

The credential file is ``<data_dir>/tv_credentials.json`` (mode 0600; the client id
and cookie in it are secrets and are never logged or returned). A bare
``app.include_router(tv.router)`` also works -- the router then resolves a service
from ``app.state.tv`` / ``bridge.tv``, else builds one beside the database -- but
explicit construction is preferred so the data directory is a deliberate choice.
No lifespan close is needed: clients are per-operation. An optional
``BDZBRIDGE_TV_HOST``-style setting is *not* read here; the host is whatever the
owner registered in the PWA and is stored in the credential file.

Later phase -- KJ reservation create/edit/delete, own-only, through proposals
(design only; no write code in this package):

The owner's rule mirrors the recorder's: reservations Muse itself inserted may be
edited/deleted through approval; everything else on the television is view-only.
That reuses the Phase A proposal machinery rather than inventing a second one:

- Proposal kinds gain ``tv_create`` / ``tv_update`` / ``tv_delete`` (or a
  ``target`` field of "recorder" | "tv" beside the existing kinds). The proposal
  token creates, the Ingress session approves with CSRF + payload hash, exactly as
  now; approval executes against this package's client (addSchedule 1.1/1.0,
  addSchedule 1.2 with the row id for a repeat change, deleteSchedule 1.1/1.0 --
  all measured upstream in ScalarClient.swift / TVSchedule.swift).
- "Own-only" needs a ledger, because the television does not say who made a
  reservation: when an approved tv_create executes, record the created row's
  identity (id + uri + eventId, or start/duration for a 1.0 by-times row) in the
  store, in the same transaction style as the proposal decision. tv_update /
  tv_delete proposals are then accepted only for ledger rows, and approval
  re-reads getScheduleList and re-verifies the row is still the same programme
  on the same channel (upstream's ``isStill`` rule) before sending anything --
  the snapshot/hash check proposals already do, with the row's exact read values
  (uri, raw startDateTime, title, durationSec, type, id) as the snapshot, since
  deleteSchedule has only been seen to accept the row sent back as read.
  TVReservation already carries those exact values for this purpose.
- A row that has vanished or changed leaves the proposal pending, as recorder
  updates do; a delete removes the ledger entry only after the television
  confirms. Rows the owner made on the television itself never enter the ledger
  and so can never be proposed against -- view-only, enforced server-side.
"""
from .client import CredentialFile, ScalarTVClient, TVCredentials, TVError, TVNotRegistered
from .router import make_router, router
from .service import TVService

__all__ = ["CredentialFile", "ScalarTVClient", "TVCredentials", "TVError", "TVNotRegistered",
           "TVService", "make_router", "router"]
