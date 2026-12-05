from __future__ import annotations

from types import SimpleNamespace

import pytest

from bdzbridge.config import Settings
from bdzbridge.recorder import wol
from bdzbridge.services import session
from bdzbridge.state import Bridge
from bdzbridge.store import Store
from tests.conftest import FakeRecorder

WIRED = "f8:4e:17:00:00:00"
WIFI = "f8:4e:17:00:00:01"
HOST = "192.0.2.6"


def test_magic_packet_layout():
    pkt = wol.magic_packet("f8:4e:17:00:00:00")
    assert len(pkt) == 102 and pkt[:6] == b"\xff" * 6 and pkt[6:12] == bytes.fromhex("f84e17000000") and pkt[96:] == pkt[6:12]
    with pytest.raises(ValueError):
        wol.magic_packet("12:34")


def test_normalize_mac_from_arp_output():
    assert wol.normalize_mac("? (192.0.2.63) at f8:4e:17:00:00:00 on en0 ifscope [ethernet]") == "f8:4e:17:00:00:00"
    assert wol.normalize_mac("192.0.2.63 dev eth0 lladdr F8:4E:17:00:00:00 REACHABLE") == "f8:4e:17:00:00:00"
    assert wol.normalize_mac("192.0.2.63 (incomplete)") is None


def test_a_macos_arp_line():
    assert wol.mac_in_neighbour_table(f"? ({HOST}) at F8:4E:17:0:0:0 on en0 ifscope [ethernet]", HOST) == WIRED


def test_a_linux_neighbour_line():
    assert wol.mac_in_neighbour_table(f"{HOST} dev eth0 lladdr {WIFI} REACHABLE", HOST) == WIFI


def test_a_windows_arp_table_with_hyphens():
    text = f"\nInterface: 192.0.2.1 --- 0x5\n  Internet Address      Physical Address      Type\n  {HOST}          f8-4e-17-00-00-00     dynamic\n"
    assert wol.mac_in_neighbour_table(text, HOST) == WIRED


def test_the_example_mac_in_windows_help_is_nobodys():
    text = "Displays and modifies the IP-to-Physical address translation tables.\n  Example:\n  > arp -s 198.51.100.212   00-aa-00-62-c6-09\n"
    assert wol.mac_in_neighbour_table(text, HOST) is None


def test_a_host_that_is_only_a_part_of_an_address_does_not_match():
    assert wol.mac_in_neighbour_table(f"{HOST}3 dev eth0 lladdr {WIFI} REACHABLE", HOST) is None
    assert wol.mac_in_neighbour_table(f"1{HOST} dev eth0 lladdr {WIFI} REACHABLE", HOST) is None


class _Process:
    def __init__(self, out: bytes):
        self.out = out

    async def communicate(self):
        return self.out, b""


@pytest.mark.parametrize("os_name, first", [("nt", ["arp", "-a", HOST]), ("posix", ["/usr/sbin/arp", "-n", HOST])])
async def test_the_table_is_read_with_the_os_s_own_command(monkeypatch, os_name, first):
    asked = []

    async def run(*argv, **_):
        asked.append(list(argv))
        return _Process(f"  {HOST}          f8-4e-17-00-00-00     dynamic\n".encode())

    monkeypatch.setattr(wol.os, "name", os_name)
    monkeypatch.setattr(wol.shutil, "which", lambda name: "/usr/bin/" + name)
    monkeypatch.setattr(wol.asyncio, "create_subprocess_exec", run)
    assert await wol.mac_for(HOST) == WIRED
    assert asked[0] == first


async def test_a_host_given_by_name_is_looked_up_in_the_table_by_its_address(monkeypatch):
    asked = []

    async def run(*argv, **_):
        asked.append(list(argv))
        return _Process(f"? ({HOST}) at {WIFI} on en0 ifscope [ethernet]\n".encode())

    monkeypatch.setattr(wol.os, "name", "posix")
    monkeypatch.setattr(wol.shutil, "which", lambda name: "/usr/bin/" + name)
    monkeypatch.setattr(wol.asyncio, "create_subprocess_exec", run)
    monkeypatch.setattr(wol.socket, "getaddrinfo", lambda host, *a, **k: [(2, 1, 6, "", (HOST, 0))])
    assert await wol.mac_for("recorder.local") == WIFI
    assert asked[0][-1] == HOST


def test_a_send_that_fails_does_not_stop_the_rest(monkeypatch):
    tried = []

    class Socket:
        def __init__(self, *a):
            pass

        def __enter__(self):
            return self

        def __exit__(self, *a):
            return False

        def setsockopt(self, *a):
            pass

        def sendto(self, packet, address):
            tried.append(address[0])
            if address[0] == HOST:
                raise OSError(64, "Host is down")

    monkeypatch.setattr(wol.socket, "socket", Socket)
    assert wol.send_magic(WIFI, ("255.255.255.255", HOST, "192.0.2.255")) == 4
    assert tried == ["255.255.255.255", "255.255.255.255", HOST, HOST, "192.0.2.255", "192.0.2.255"]


def test_a_broadcast_or_empty_entry_is_not_a_mac():
    assert wol.mac_in_neighbour_table(f"{HOST} dev eth0 lladdr ff:ff:ff:ff:ff:ff", HOST) is None
    assert wol.mac_in_neighbour_table(f"{HOST} at 00:00:00:00:00:00", HOST) is None


async def test_wake_sends_to_every_mac(monkeypatch):
    sent = []

    async def up(host, port, timeout=2.0):
        return True

    monkeypatch.setattr(wol, "send_magic", lambda mac, broadcasts=(), ports=(): sent.append((mac, broadcasts)))
    monkeypatch.setattr(wol, "port_open", up)
    assert await wol.wake(HOST, [WIRED, WIFI]) is True
    assert [m for m, _ in sent] == [WIRED, WIFI]
    assert all(b == ("255.255.255.255", "192.0.2.255", HOST) for _, b in sent)


def client_saying(answer):
    async def private_ip():
        if isinstance(answer, Exception):
            raise answer
        return answer

    class Lock:
        async def __aenter__(self):
            return self

        async def __aexit__(self, *a):
            return False

    return SimpleNamespace(lock=Lock(), xsrs=SimpleNamespace(private_ip=private_ip))


@pytest.fixture
def arp(monkeypatch):
    async def mac_for(host):
        return "f8:4e:17:00:00:09"
    monkeypatch.setattr(wol, "mac_for", mac_for)


@pytest.mark.parametrize("answer, expected", [
    ({"macAddress": WIRED, "wirelessMacAddress": WIFI}, [WIRED, WIFI]),
    ({"macAddress": WIRED, "wirelessMacAddress": ""}, [WIRED]),
    ({"macAddress": WIRED, "wirelessMacAddress": "00:00:00:00:00:00"}, [WIRED]),
    ({"macAddress": WIRED, "wirelessMacAddress": WIRED.upper()}, [WIRED]),
    ({"macAddress": WIRED, "wirelessMacAddress": "ff:ff:ff:ff:ff:ff"}, [WIRED]),
    ({"macAddress": WIRED}, [WIRED]),
    ({"macAddress": "", "wirelessMacAddress": WIFI}, [WIFI]),
    ({"macAddress": "", "wirelessMacAddress": ""}, ["f8:4e:17:00:00:09"]),
    (RuntimeError("no answer"), ["f8:4e:17:00:00:09"]),
])
async def test_the_macs_the_recorder_gives(arp, answer, expected):
    assert await session._discover_macs(client_saying(answer), HOST) == expected


async def test_no_mac_anywhere_is_an_empty_list(monkeypatch):
    async def none(host):
        return None
    monkeypatch.setattr(wol, "mac_for", none)
    assert await session._discover_macs(client_saying(RuntimeError("x")), HOST) == []


async def test_the_second_mac_is_kept_and_a_wired_only_recorder_drops_it(tmp_path, monkeypatch):
    settings = Settings(recorder_host="", api_token="t", db_path=str(tmp_path / "a.sqlite3"), epg_refresh_on_start=False)
    store = Store(settings.db_path)
    bridge = Bridge(settings, FakeRecorder(), store)
    found = [[WIRED, WIFI]]

    class Client(FakeRecorder):
        def __init__(self, host):
            super().__init__()
            self.host = host

        async def discover(self):
            return SimpleNamespace(udn="uuid:one", friendly_name="BDR")

        async def close(self):
            pass

    async def discover_macs(client, host):
        return found[0]
    monkeypatch.setattr(session, "RecorderClient", Client)
    monkeypatch.setattr(session, "_discover_macs", discover_macs)

    await session.set_recorder(bridge, "192.0.2.10")
    assert session.macs(bridge) == [WIRED, WIFI] and session.mac(bridge) == WIRED
    found[0] = [WIRED]
    await session.set_recorder(bridge, "192.0.2.10")
    assert store.get_meta("recorder_wireless_mac") is None and session.macs(bridge) == [WIRED]
    settings.recorder_mac = WIFI
    assert session.macs(bridge) == [WIFI]
    await bridge.close()


def test_forgetting_a_recorder_clears_its_wireless_mac(tmp_path):
    store = Store(str(tmp_path / "a.sqlite3"))
    store.set_meta("recorder_wireless_mac", WIFI)
    store.forget_recorder()
    assert store.get_meta("recorder_wireless_mac") is None
