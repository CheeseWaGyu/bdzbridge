"""SQLite cache of the recorder's EPG plus the app's own data (rules, channel preferences, title summaries, meta).

Reads are cheap; a refresh replaces the guide per broadcasting type. `Store` is assembled from one mixin per area."""
from __future__ import annotations

from .base import SCHEMA_VERSION, ProgramRow, StoreBase, search_norm
from .guide import GuideMixin
from .ledger import LedgerMixin
from .proposals import ProposalsMixin
from .rules import RulesMixin
from .titles import TitlesMixin
from .tv_ledger import TVLedgerMixin

__all__ = ["SCHEMA_VERSION", "ProgramRow", "Store", "search_norm"]


class Store(GuideMixin, RulesMixin, TitlesMixin, ProposalsMixin, LedgerMixin, TVLedgerMixin, StoreBase):
    def __init__(self, path: str):
        super().__init__(path)
        # one-time seed of the Muse reservation ledger from executed proposals
        # made before the ledger existed; a no-op once its meta flag is set
        self.backfill_muse_ledger()
