from __future__ import annotations

import ipaddress
import secrets
from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict

# The token .env.example carries. Accepting it would leave a server copied from the example, and never edited,
# locked with a word anybody can read in the repository.
PLACEHOLDER_TOKEN = "change-me"


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="BDZBRIDGE_", env_file=".env", extra="ignore")

    recorder_host: str = ""             # empty = use the host saved via the API, else start unconfigured;
                                        # when set, it also pins PUT /recorder to this host (EW510 fork hardening)
    api_docs: bool = True               # serve /docs, /redoc and /openapi.json; the HA add-on turns this off
    recorder_mac: str = ""              # for Wake-on-LAN; default: the recorder's own wired and Wi-Fi MACs, asked of it when it is selected (the ARP table if it does not answer)
    scan_networks: str = ""             # comma-separated CIDRs to scan; default: the primary interface's /24
    api_token: str = ""                 # empty (or the example's placeholder) = generate one at startup and print it
    read_token: str = ""                # optional read-only token (GET/HEAD only, enforced in api/deps.py);
                                        # empty (or the placeholder) = no read-only access. Must differ from
                                        # api_token: equality is a startup error, never silently full power
    proposal_token: str = ""            # proposal-only role: may create reservation proposals and read their
                                        # status, never execute them (approval is Ingress-session only).
                                        # Empty = no proposal access. Must differ from api_token and read_token.
    playback_token: str = ""            # playback-only role: GET/HEAD plus starting/pausing/stopping playback
                                        # of a recorded title, nothing else. Empty = no playback access.
                                        # Must differ from api_token, read_token and proposal_token.
    db_path: str = "data/bdzbridge.sqlite3"
    epg_refresh_hours: float = 3.0
    epg_refresh_on_start: bool = True
    default_quality: str = "LSR"        # DR/XR/XSR/SR/LSR/LR/ER/EER
    default_repeat: str = "none"
    static_dir: str = ""                # built web app to serve at "/"; default: ../web/dist next to this package if present
    bind_host: str = "127.0.0.1"
    bind_port: int = 8000
    ingress_proxy_ips: str = "172.30.32.1,172.30.32.2"
    # notifications for auto-reservation: e-mail over SMTP and/or a JSON webhook (both optional)
    smtp_host: str = ""
    smtp_port: int = 587                # 465 = implicit TLS, otherwise STARTTLS when smtp_starttls is on
    smtp_starttls: bool = True
    smtp_user: str = ""
    smtp_password: str = ""
    smtp_from: str = ""                 # default: smtp_user
    notify_to: str = ""                 # comma-separated recipients
    notify_webhook: str = ""            # POST {"subject", "body", "title", "message"} as JSON (ntfy, chat hooks, ...)
    notify_free_gb: float = 50.0        # warn once when the HDD's free space drops below this (0 = never)

    @property
    def trusted_ingress_ips(self) -> frozenset[ipaddress.IPv4Address | ipaddress.IPv6Address]:
        try:
            return frozenset(ipaddress.ip_address(value.strip())
                             for value in self.ingress_proxy_ips.split(",") if value.strip())
        except ValueError as exc:
            raise ValueError("BDZBRIDGE_INGRESS_PROXY_IPS must be a comma-separated list of IP addresses") from exc

    def ensure_token(self) -> str:
        _ = self.trusted_ingress_ips
        if self.api_token in ("", PLACEHOLDER_TOKEN):
            why = f"is still the example's {PLACEHOLDER_TOKEN!r}, which is not accepted" if self.api_token else "not set"
            self.api_token = secrets.token_urlsafe(24)
            print(f"[bdzbridge] BDZBRIDGE_API_TOKEN {why}; generated one for this run: {self.api_token}")
        if self.read_token == PLACEHOLDER_TOKEN:
            self.read_token = ""        # the example's placeholder is not a credential, read-only or otherwise
        if self.proposal_token == PLACEHOLDER_TOKEN:
            self.proposal_token = ""
        if self.playback_token == PLACEHOLDER_TOKEN:
            self.playback_token = ""
        if self.read_token and secrets.compare_digest(self.read_token.encode(), self.api_token.encode()):
            # Fail closed: a "read-only" token equal to the full token would silently be full power for
            # whoever it was handed to. Refusing to start forces the operator to pick a distinct value.
            raise ValueError("BDZBRIDGE_READ_TOKEN must differ from BDZBRIDGE_API_TOKEN")
        if self.proposal_token and (
                secrets.compare_digest(self.proposal_token.encode(), self.api_token.encode())
                or (self.read_token and secrets.compare_digest(self.proposal_token.encode(), self.read_token.encode()))
                or (self.playback_token and secrets.compare_digest(self.proposal_token.encode(), self.playback_token.encode()))):
            # Same fail-closed rule: the proposal role must never silently be a stronger one.
            raise ValueError("BDZBRIDGE_PROPOSAL_TOKEN must differ from BDZBRIDGE_API_TOKEN, "
                             "BDZBRIDGE_READ_TOKEN and BDZBRIDGE_PLAYBACK_TOKEN")
        if self.playback_token and (
                secrets.compare_digest(self.playback_token.encode(), self.api_token.encode())
                or (self.read_token and secrets.compare_digest(self.playback_token.encode(), self.read_token.encode()))
                or (self.proposal_token and secrets.compare_digest(self.playback_token.encode(), self.proposal_token.encode()))):
            raise ValueError("BDZBRIDGE_PLAYBACK_TOKEN must differ from BDZBRIDGE_API_TOKEN, "
                             "BDZBRIDGE_READ_TOKEN and BDZBRIDGE_PROPOSAL_TOKEN")
        return self.api_token

    def ensure_db_dir(self) -> None:
        Path(self.db_path).parent.mkdir(parents=True, exist_ok=True)
