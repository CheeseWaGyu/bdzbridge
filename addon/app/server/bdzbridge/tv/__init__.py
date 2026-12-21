"""The Sony BRAVIA television (KJ-49X8500C) through its Scalar Web API.

Registration (actRegister PIN pairing, Ingress-session only), a capability probe
that is safe to paste in chat, read-only reservations / recordings / storage,
and reservation writes through the proposal machinery. Recordings are view-only
by the owner's decision: no delete or protection write exists in this package,
and none should be added here.

Reservation writes (owner's rule, 2026-12-21, mirroring the recorder's):
``tv_create`` / ``tv_update`` / ``tv_delete`` proposals -- the proposal token
creates, the Ingress session approves with CSRF + payload hash, exactly as for
the recorder -- implemented in ``api/routers/proposals_tv.py`` over this
package's client. Update/delete may target only reservations Muse itself
inserted through an approved tv_create, recorded in the store's TV ledger
(``store/tv_ledger.py``, its own table); everything else on the television is
view-only, enforced server-side at proposal creation and again at approval.
The ledger entries and pending TV proposals are bound to a unique registration
generation, so re-pairing another television cannot transfer that authority.
Measured shapes: create is addSchedule 1.1 with the programme id (1.0 by its
times without one; 1.2 is only a held row's repeat change), the channel uri is
the television's own station-list spelling, delete is deleteSchedule 1.0 with
the row's six fields as read, and no quality is ever sent (the television
records in DR, so another quality is refused at proposal time).

Wiring (app.py): one ``TVService`` beside the database, included as
``make_router(service)`` and also left on ``app.state.tv`` so the proposals
router executes through the same instance (same credential file, same writer
lock). The credential file is ``<data_dir>/tv_credentials.json`` (mode 0600;
the client id and cookie in it are secrets and are never logged or returned).
A bare ``app.include_router(tv.router)`` also works -- the router then resolves
a service from ``app.state.tv`` / ``bridge.tv``, else builds one beside the
database. No lifespan close is needed: clients are per-operation. The host is
whatever the owner registered in the PWA, stored in the credential file; no
environment setting names it.
"""
from .client import CredentialFile, ScalarTVClient, TVCredentials, TVError, TVNotRegistered
from .router import make_router, router
from .service import TVService

__all__ = ["CredentialFile", "ScalarTVClient", "TVCredentials", "TVError", "TVNotRegistered",
           "TVService", "make_router", "router"]
