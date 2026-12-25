from __future__ import annotations

import dataclasses
import json
import sqlite3
from datetime import datetime

from fastapi.testclient import TestClient

from bdzbridge.api.app import create_app
from bdzbridge.config import Settings
from bdzbridge.recorder import wol
from bdzbridge.recorder.epg import JST
from bdzbridge.recorder.xsrs import Reservation, XsrsError
from bdzbridge.state import Bridge
from bdzbridge.store import Store
from tests.conftest import (
    TOKEN,
    FakeNotifier,
    FakeRecorder,
    H,
    autorec_client,
    free_space,
    raising,
    recorder_answering,
    soap_answer,
    usb_disk,
)


def test_rules_reserve_matching_programs_once(client):
    c = autorec_client(client)
    r = c.post("/api/v1/rules", headers=H, json={"query": "sample"}, params={"run": "true"})
    assert r.status_code == 201 and r.json()["quality"] == "LSR" and r.json()["title_only"] is True
    rid = r.json()["id"]
    assert [m["event_id"] for m in c.get(f"/api/v1/rules/{rid}/matches", headers=H).json()] == [14794]
    res = [x for x in c.get("/api/v1/reservations", headers=H).json() if x["event_id"] == 14794]
    assert len(res) == 1 and res[0]["title"] == "日曜劇場「ＳＡＭＰＬＥ」" and res[0]["quality"] == "LSR"
    logs = c.get("/api/v1/rules/log", headers=H).json()
    assert [(x["status"], x["event_id"], x["rule_query"]) for x in logs] == [("reserved", 14794, "sample")]
    sent = c.bridge.notifier.sent
    assert len(sent) == 1 and sent[0][0] == "[bdzbridge] 自動予約 1 件" and "ＳＡＭＰＬＥ" in sent[0][1] and "「ＳＡＭＰＬＥ」" in sent[0][1]
    # a second pass finds nothing new and stays quiet
    run = c.post("/api/v1/rules/run", headers=H).json()
    assert (run["checked"], run["reserved"], run["notified"]) == (1, 0, []) and len(sent) == 1
    # disabled rules are skipped; deleting removes the rule and its log
    assert c.patch(f"/api/v1/rules/{rid}", headers=H, json={"enabled": False}).json()["enabled"] is False
    assert c.post("/api/v1/rules/run", headers=H).json()["rules"] == 0
    assert c.delete(f"/api/v1/rules/{rid}", headers=H).status_code == 204
    assert c.get("/api/v1/rules", headers=H).json() == [] and c.get("/api/v1/rules/log", headers=H).json() == []
    assert c.delete(f"/api/v1/rules/{rid}", headers=H).status_code == 404

def test_rules_report_conflicts_without_reserving(client):
    c = autorec_client(client)
    other = Reservation("0x9", "別の予約", datetime(2026, 9, 14, 6, 0, tzinfo=JST), 900, "1", 2, 1040, None, 240, False, False, "HDD", None, "2000")
    c.bridge.recorder.xsrs.conflict_with = [other]
    c.post("/api/v1/rules", headers=H, json={"query": "あさのサンプル", "quality": "DR"})
    run = c.post("/api/v1/rules/run", headers=H).json()
    assert (run["reserved"], run["conflicts"], run["notified"]) == (0, 1, ["email"])
    assert not [x for x in c.get("/api/v1/reservations", headers=H).json() if x["event_id"] == 14793]
    log = c.get("/api/v1/rules/log", headers=H).json()[0]
    assert log["status"] == "conflict" and log["message"] == "別の予約"
    assert "重複" in c.bridge.notifier.sent[0][0]

def test_an_unreadable_answer_costs_one_programme_and_a_busy_one_is_asked_again(client):
    c = autorec_client(client)
    # the conflict checks, in order: the first programme's answered 503 each of the three times it is sent, the
    # second's with a page that is not XML, which used to end the pass with a ParseError; the next pass asks about
    # the first again
    checks = [(503, "Service Unavailable")] * 3 + [(500, "Internal Server Error"),
                                                   (200, soap_answer("X_GetConflictList", "<Result></Result>"))]

    def answer(action):
        if action == "X_GetConflictList":
            return checks.pop(0)
        if action == "X_CreateRecordSchedule":
            return 200, soap_answer(action, "<RecordScheduleID>0x1</RecordScheduleID>")
        return 200, soap_answer(action, "<Result></Result>")
    c.bridge.recorder.xsrs = recorder_answering(answer)
    rid = c.post("/api/v1/rules", headers=H, json={"query": "サンプル"}).json()["id"]
    assert len(c.get(f"/api/v1/rules/{rid}/matches", headers=H).json()) == 2
    first = c.post("/api/v1/rules/run", headers=H).json()
    assert (first["checked"], first["reserved"], first["errors"]) == (2, 0, 1)
    second = c.post("/api/v1/rules/run", headers=H).json()
    assert (second["reserved"], second["errors"]) == (1, 0) and checks == []
    log = c.get("/api/v1/rules/log", headers=H).json()
    assert sorted(x["status"] for x in log) == ["error", "reserved"] and log[0]["event_id"] != log[1]["event_id"]

def test_rules_run_after_epg_refresh(client):
    c = autorec_client(client)
    c.post("/api/v1/rules", headers=H, json={"query": "ニュース", "title_only": False})
    res = c.post("/api/v1/epg/refresh", headers=H).json()
    assert res["auto"]["reserved"] == 1 and c.bridge.last_autorec["reserved"] == 1
    assert c.get("/api/v1/notify", headers=H).json()["configured"] is True

def test_watch_state_and_monitor(client):
    ts = {t["id"]: t for t in client.get("/api/v1/titles", headers=H).json()}
    assert ts["0x0000010000034d78"]["watch_state"] == "unwatched"
    assert ts["0x0000010000034d79"]["watch_state"] == "partway" and ts["0x0000010000034d79"]["resume_sec"] == 754
    assert ts["0x0000010000034d7a"]["watch_state"] == "watched"
    c = autorec_client(client)
    r = c.post("/api/v1/monitor/run", headers=H).json()  # the fake recorder has 8.5 GB free
    assert r["low_space"] is True and r["free_gb"] == 8.6 and r["notified"] == ["email"]
    assert "HDD 残量警告" in c.bridge.notifier.sent[-1][0]
    assert c.post("/api/v1/monitor/run", headers=H).json()["low_space"] is False and len(c.bridge.notifier.sent) == 1
    # a reservation the recorder flags as conflicting is reported once
    other = Reservation("0x7", "重なる予約", datetime(2026, 9, 14, 20, 0, tzinfo=JST), 900, "1", 2, 1040, None, 240, False, True, "HDD", None, "2000")
    c.bridge.recorder.xsrs.reservations.append(other)
    r = c.post("/api/v1/monitor/run", headers=H).json()
    assert r["new_conflicts"] == ["0x7"] and "予約の重複 1 件" in c.bridge.notifier.sent[-1][0] and "重なる予約" in c.bridge.notifier.sent[-1][1]
    assert c.post("/api/v1/monitor/run", headers=H).json()["new_conflicts"] == [] and len(c.bridge.notifier.sent) == 2

def test_a_renumbered_conflict_is_not_reported_again(client):
    c = autorec_client(client)
    x = c.bridge.recorder.xsrs
    auto = Reservation("0x7", "おまかせの予約", datetime(2026, 9, 14, 20, 0, tzinfo=JST), 900, "1", 2, 1040, 99, 240, False, True,
                       "HDD", None, "1100")
    x.reservations.append(auto)
    # remembered by id, as a server before this one kept them: still not reported again
    c.bridge.store.set_meta("notified_conflicts", json.dumps(["0x7"]))
    assert c.post("/api/v1/monitor/run", headers=H).json()["new_conflicts"] == []
    # the recorder works through the guide again and gives its own reservations new ids, the programmes unchanged
    x.reservations = [dataclasses.replace(auto, id="0x2a")]
    assert c.post("/api/v1/monitor/run", headers=H).json()["new_conflicts"] == []
    # one at another hour is another conflict
    x.reservations.append(dataclasses.replace(auto, id="0x2b", start=datetime(2026, 9, 15, 20, 0, tzinfo=JST)))
    assert c.post("/api/v1/monitor/run", headers=H).json()["new_conflicts"] == ["0x2b"]
    assert [s for s, _ in c.bridge.notifier.sent if "予約の重複" in s] == ["[bdzbridge] 予約の重複 1 件"]

def test_monitor_warns_again_only_after_space_recovers(client):
    c = autorec_client(client)
    x = c.bridge.recorder.xsrs
    assert c.post("/api/v1/monitor/run", headers=H).json()["low_space"] is True
    x.record_destination_info = lambda destination="HDD": free_space(55e9)  # above 50 but below the 60 GB re-arm line
    assert c.post("/api/v1/monitor/run", headers=H).json()["low_space"] is False
    x.record_destination_info = lambda destination="HDD": free_space(200e9)
    assert c.post("/api/v1/monitor/run", headers=H).json()["low_space"] is False  # recovered: warning re-armed
    x.record_destination_info = lambda destination="HDD": free_space(10e9)
    assert c.post("/api/v1/monitor/run", headers=H).json()["low_space"] is True
    assert len(c.bridge.notifier.sent) == 2

def test_the_usb_disk_is_warned_about_once_and_another_disk_too(client):
    c = autorec_client(client)
    x = c.bridge.recorder.xsrs
    x.usb = usb_disk(free_mb=10_000)

    def run():
        return c.post("/api/v1/monitor/run", headers=H).json()
    first = run()
    assert first["low_space_usb"] is True and first["usb_free_gb"] == 10.0
    assert "ＵＳＢ ＨＤＤ１ の残りが 10.0 GB です" in c.bridge.notifier.sent[-1][1]
    assert "USB HDD 残量警告" in c.bridge.notifier.sent[-1][0]
    assert run()["low_space_usb"] is False
    x.usb = usb_disk(name="別のディスク", free_mb=10_000, registered="2026-02-02T03:04:05+0900")
    assert run()["low_space_usb"] is True
    x.usb = usb_disk(name="別のディスク", free_mb=500_000, registered="2026-02-02T03:04:05+0900")
    assert run()["low_space_usb"] is False
    x.usb = usb_disk(name="別のディスク", free_mb=10_000, registered="2026-02-02T03:04:05+0900")
    assert run()["low_space_usb"] is True


def test_a_disk_not_answered_for_is_not_warned_about(client):
    c = autorec_client(client)
    x = c.bridge.recorder.xsrs
    x.usb = usb_disk(free_mb=100_000)
    c.post("/api/v1/monitor/run", headers=H)
    x.usb = None
    assert c.post("/api/v1/monitor/run", headers=H).json()["usb_free_gb"] is None


def test_monitor_free_space_check_can_be_disabled(tmp_path, monkeypatch):

    async def _reachable(host, port, timeout=2.0):
        return True

    monkeypatch.setattr(wol, "port_open", _reachable)
    settings = Settings(recorder_host="127.0.0.1", api_token=TOKEN, db_path=str(tmp_path / "m.sqlite3"), epg_refresh_on_start=False,
                        notify_free_gb=0)
    store = Store(settings.db_path)
    bridge = Bridge(settings, FakeRecorder(), store)
    bridge.notifier = FakeNotifier()
    with TestClient(create_app(settings, bridge)) as c:
        r = c.post("/api/v1/monitor/run", headers=H).json()
    assert r["free_gb"] is None and r["low_space"] is False and bridge.notifier.sent == []

def test_hidden_channels_are_skipped_by_rules(client):
    c = autorec_client(client)
    c.put("/api/v1/channels/td/prefs", headers=H, json={"hidden": [1024]})
    rid = c.post("/api/v1/rules", headers=H, json={"query": "sample"}).json()["id"]
    assert c.get(f"/api/v1/rules/{rid}/matches", headers=H).json() == []
    assert c.post("/api/v1/rules/run", headers=H).json()["reserved"] == 0
    c.put("/api/v1/channels/td/prefs", headers=H, json={"hidden": []})
    assert [m["event_id"] for m in c.get(f"/api/v1/rules/{rid}/matches", headers=H).json()] == [14794]

def test_rules_match_description_when_not_title_only(client):
    c = autorec_client(client)
    only = c.post("/api/v1/rules", headers=H, json={"query": "朝のニュース", "title_only": True}).json()
    wide = c.post("/api/v1/rules", headers=H, json={"query": "朝のニュース", "title_only": False}).json()
    assert c.get(f"/api/v1/rules/{only['id']}/matches", headers=H).json() == []
    assert [m["event_id"] for m in c.get(f"/api/v1/rules/{wide['id']}/matches", headers=H).json()] == [14792]


def test_recorder_rules_are_made_on_the_recorder_and_deleted_there(client):
    r = client.post("/api/v1/recorder-rules", headers=H,
                    json={"keywords": [" サンプル ", "テスト"], "excluded": ["ダミー"], "logic": "AND",
                          "genre_level1": 5, "genre_level2": 0, "time_scope": "NIGHT", "broadcasting_scope": "TRD", "quality": "XSR"})
    assert r.status_code == 201, r.text
    made = r.json()
    assert made["keywords"] == ["サンプル", "テスト"] and made["excluded"] == ["ダミー"]
    assert made["logic"] == "AND" and made["logic_label"] == "すべてのキーワードを含む"
    assert made["genres"][0] == {"level1": 5, "level2": 0, "label": "バラエティ", "label2": "クイズ"}
    assert made["time_scope_label"] == "夜" and made["broadcasting_scope_label"] == "地上放送"
    assert made["quality"] == "XSR" and made["quality_4k"] is None and made["destination"] == "HDD"
    assert made["name"] == "サンプル/テスト"  # the fake composes one the way the recorder does
    listed = client.get("/api/v1/recorder-rules", headers=H).json()
    assert [x["id"] for x in listed] == [made["id"]]
    assert client.delete(f"/api/v1/recorder-rules/{made['id']}", headers=H).status_code == 204
    assert client.get("/api/v1/recorder-rules", headers=H).json() == []


def test_recorder_rule_defaults_and_limits(client):
    r = client.post("/api/v1/recorder-rules", headers=H, json={"keywords": ["サンプル"]})
    assert r.status_code == 201, r.text
    made = r.json()
    assert made["logic"] == "OR" and made["time_scope"] == "ALL" and made["broadcasting_scope"] == "ALL"
    assert made["quality"] == "LSR" and made["genres"] == []   # the server's default quality
    assert made["quality_4k"] == "LSR"   # every wave, so the 4K ones too rather than the recorder's DR
    assert client.post("/api/v1/recorder-rules", headers=H, json={"keywords": []}).status_code == 422
    assert client.post("/api/v1/recorder-rules", headers=H, json={"keywords": [], "genre_level2": 0}).status_code == 422
    whole = client.post("/api/v1/recorder-rules", headers=H, json={"keywords": [], "genre_level1": 5, "time_scope": "MORNING",
                                                                  "broadcasting_scope": "BSD"}).json()
    assert whole["genres"] == [{"level1": 5, "level2": None, "label": "バラエティ", "label2": None}]
    assert whole["keywords"] == []
    assert whole["time_scope_label"] == "朝" and whole["broadcasting_scope_label"] == "BS放送"
    assert client.post("/api/v1/recorder-rules", headers=H, json={"keywords": ["a"] * 6}).status_code == 422
    assert client.post("/api/v1/recorder-rules", headers=H, json={"keywords": ["a"], "excluded": ["x", "y", "z"]}).status_code == 422
    assert client.post("/api/v1/recorder-rules", headers=H, json={"keywords": ["a"], "logic": "XOR"}).status_code == 422


def test_deleting_a_condition_the_recorder_no_longer_holds_is_a_404(client):
    async def not_held(rule_id):
        raise XsrsError("X_DeletePrefRecSetting", 500, "892")
    client.bridge.recorder.xsrs.delete_recorder_rule = not_held
    r = client.delete("/api/v1/recorder-rules/0x1", headers=H)
    assert r.status_code == 404 and "この条件がありません" in r.json()["detail"]


def test_a_condition_the_recorder_does_not_hold_is_a_404_and_any_other_error_a_502(client):
    fx = client.bridge.recorder.xsrs
    for code, status in (("892", 404), ("402", 502)):
        error = XsrsError("X_DeletePrefRecSetting", 500, code)
        fx.delete_recorder_rule = raising(error)
        r = client.delete("/api/v1/recorder-rules/0x1", headers=H)
        assert (code, r.status_code, r.json()["detail"]) == (code, status, error.explanation)


def test_a_recorders_error_at_its_conditions_is_a_bad_gateway_in_its_own_words(client):
    fx = client.bridge.recorder.xsrs
    error = XsrsError("X_GetPrefRecSettingList", 500, "501")
    fx.list_recorder_rules = raising(error)
    r = client.get("/api/v1/recorder-rules", headers=H)
    assert (r.status_code, r.json()["detail"]) == (502, error.explanation)
    error = XsrsError("X_CreatePrefRecSetting", 500, "402")
    fx.create_recorder_rule = raising(error)
    r = client.post("/api/v1/recorder-rules", headers=H, json={"keywords": ["サンプル"]})
    assert (r.status_code, r.json()["detail"]) == (502, error.explanation)


def test_a_condition_for_a_usb_disk_that_cannot_be_had_says_so(client):
    r = client.post("/api/v1/recorder-rules", headers=H, json={"keywords": ["サンプル"], "destination": "USBHDD"})
    assert (r.status_code, r.json()["detail"]) == (409, "USBHDD はいま使えません。別の録画先を選んでください。")


def test_a_condition_goes_to_the_disk_chosen(client):
    fx = client.bridge.recorder.xsrs
    body = {"keywords": ["サンプル"], "destination": "USBHDD"}
    assert client.post("/api/v1/recorder-rules", headers=H, json=body).status_code == 409
    fx.usb = usb_disk()
    r = client.post("/api/v1/recorder-rules", headers=H, json=body)
    assert r.status_code == 201 and r.json()["destination"] == "USBHDD"


def test_a_rule_reserves_on_its_disk(client):
    c = autorec_client(client)
    fx = c.bridge.recorder.xsrs
    fx.usb = usb_disk()
    c.post("/api/v1/rules", headers=H, json={"query": "サンプル", "destination": "USBHDD"})
    assert c.post("/api/v1/rules/run", headers=H).json()["reserved"] == 2
    assert all("<recordDestinationID>USBHDD</recordDestinationID>" in x for x in fx.created)


def test_a_rule_for_a_disk_not_there_reserves_nothing_and_asks_again(client):
    c = autorec_client(client)
    fx = c.bridge.recorder.xsrs
    rid = c.post("/api/v1/rules", headers=H, json={"query": "サンプル", "destination": "USBHDD"}).json()["id"]
    first = c.post("/api/v1/rules/run", headers=H).json()
    assert (first["reserved"], first["errors"]) == (0, 2) and fx.created == []
    assert "USBHDD はいま使えません" in c.bridge.notifier.sent[-1][1]
    fx.usb = usb_disk()
    assert c.post("/api/v1/rules/run", headers=H).json()["reserved"] == 2
    u = c.patch(f"/api/v1/rules/{rid}", headers=H, json={"destination": "HDD"})
    assert u.json()["destination"] == "HDD"


def test_rules_of_an_earlier_version_gain_the_disk(tmp_path):
    path = str(tmp_path / "old.sqlite3")
    db = sqlite3.connect(path)
    db.executescript("CREATE TABLE rules (id INTEGER PRIMARY KEY AUTOINCREMENT, query TEXT NOT NULL, bt TEXT, service_id INTEGER,"
                     " title_only INTEGER NOT NULL DEFAULT 1, quality TEXT NOT NULL, enabled INTEGER NOT NULL DEFAULT 1, created TEXT NOT NULL);"
                     " INSERT INTO rules (query, quality, created) VALUES ('残す', 'DR', '2026-01-01T00:00:00');")
    db.close()
    assert Store(path).rules()[0]["destination"] == "HDD"


def test_a_recorders_error_at_the_reservations_a_run_reads_is_a_bad_gateway(client):
    c = autorec_client(client)
    c.post("/api/v1/rules", headers=H, json={"query": "sample"})
    error = XsrsError("X_GetRecordScheduleList", 500, "501")
    c.bridge.recorder.xsrs.list_reservations = raising(error)
    r = c.post("/api/v1/rules/run", headers=H)
    assert (r.status_code, r.json()["detail"]) == (502, error.explanation)
