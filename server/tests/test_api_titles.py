from __future__ import annotations

import time
from datetime import datetime, timedelta

import httpx

from bdzbridge.recorder.client import RecorderClient
from bdzbridge.recorder.epg import JST, Program, Service
from bdzbridge.recorder.xsrs import XsrsError
from tests.conftest import (
    SUMMARY,
    H,
    make_title,
    raising,
    usb_disk,
    wait_job,
)


def test_titles_and_detail(client):
    ts = client.get("/api/v1/titles", headers=H).json()
    assert ts[0]["dlna_id"] == "V_216440" and ts[0]["is_new"]
    d = client.get("/api/v1/titles/0x0000010000034d78", headers=H).json()
    assert d["summary"] == SUMMARY and d["details"] == ["番組内容 本文"] and d["id"] == "0x0000010000034d78"

def test_dlna_id_names_the_disk_the_title_lives_on():
    assert RecorderClient.cds_id("0x0000010000034d78") == "V_216440"
    assert RecorderClient.cds_id("0x0000010000034d78", "USBHDD") == "USBV_216440"


def test_play_on_tv_and_stop(client):
    r = client.post("/api/v1/titles/0x0000010000034d78/play", headers=H)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["play"] == "Playing" and body["title_id"] == "0x0000010000034d78" and body["position_sec"] == 7 and body["chapter"] == 2
    assert client.bridge.recorder.xsrs.plays[-1] == ("0x0000010000034d78", "play", 0)
    st = client.get("/api/v1/recorder/playback", headers=H).json()
    assert st["play"] == "Playing"
    assert client.post("/api/v1/recorder/playback", headers=H, json={"operation": "resume"}).status_code == 409
    assert client.post("/api/v1/recorder/playback", headers=H, json={"operation": "pause"}).json()["play"] == "Paused"
    assert client.post("/api/v1/recorder/playback", headers=H, json={"operation": "resume"}).json()["play"] == "Playing"
    assert client.bridge.recorder.xsrs.plays[-1] == ("0x0000010000034d78", "pause", 0)
    r = client.post("/api/v1/recorder/playback", headers=H, json={"operation": "stop"})
    assert r.status_code == 200 and r.json()["play"] == "Stopped"
    assert client.post("/api/v1/recorder/playback", headers=H, json={"operation": "stop"}).status_code == 409

def test_title_protect_flag(client):
    r = client.patch("/api/v1/titles/0x0000010000034d78", headers=H, json={"protected": True})
    assert r.status_code == 200 and r.json() == {"id": "0x0000010000034d78", "protected": True, "is_new": None, "title": None}
    assert client.bridge.recorder.xsrs.title_updates == [("0x0000010000034d78", {"titleProtectFlag": "1"})]
    client.patch("/api/v1/titles/0x0000010000034d78", headers=H, json={"protected": False, "is_new": False})
    assert client.bridge.recorder.xsrs.title_updates[-1][1] == {"titleProtectFlag": "0", "titleNewFlag": "0"}
    assert client.patch("/api/v1/titles/0x0000010000034d78", headers=H, json={}).status_code == 422

def test_title_delete(client):
    assert client.delete("/api/v1/titles/0x0000010000034d78", headers=H).status_code == 204
    assert client.bridge.recorder.xsrs.deleted == {"0x0000010000034d78"}
    assert client.delete("/api/v1/titles/0x0000010000034d78", headers=H).status_code == 404

def test_title_groups_and_bulk_delete(client):
    groups = client.get("/api/v1/titles/groups", headers=H).json()
    assert [(g["name"], g["count"], g["protected_count"], g["size_mb"]) for g in groups] == [("録画したドラマ", 3, 1, 12676), ("別の番組", 1, 0, 900)]
    key = groups[0]["key"]
    members = client.get("/api/v1/titles", headers=H, params={"series": key}).json()
    assert [m["id"] for m in members] == ["0x0000010000034d78", "0x0000010000034d79", "0x0000010000034d7b"] and members[0]["series"] == key
    assert [g["name"] for g in client.get("/api/v1/titles/groups", headers=H, params={"genre": 0}).json()] == ["別の番組"]
    job = client.post("/api/v1/titles/delete", headers=H, json={"ids": ["0x0000010000034d78", "0x0000010000034d79", "0x1"]})
    assert job.status_code == 202 and job.json()["total"] == 3
    r = wait_job(client, job.json()["id"])
    assert r["kind"] == "delete" and r["done"] == 3 and r["error"] is None and r["cancelled"] is False
    assert r["result"]["deleted"] == ["0x0000010000034d78"]
    assert [(s["id"], s["reason"]) for s in r["result"]["skipped"]] == [("0x0000010000034d79", "protected"), ("0x1", "not found")]
    assert [g["count"] for g in client.get("/api/v1/titles/groups", headers=H).json()] == [2, 1]
    assert client.get("/api/v1/jobs/nope", headers=H).status_code == 404

def test_duplicate_scan_suggests_the_later_copy(client):
    job = client.post("/api/v1/titles/duplicates", headers=H)
    assert job.status_code == 202
    r = wait_job(client, job.json()["id"])
    assert r["error"] is None and r["total"] == 2 and r["done"] == 2
    assert len(r["result"]["sets"]) == 1
    s = r["result"]["sets"][0]
    assert s["confidence"] == "high" and [i["id"] for i in s["items"]] == ["0x0000010000034d7b", "0x0000010000034d78"]  # broadcast order
    assert s["keep"] == "0x0000010000034d7b" and s["suggest_delete"] == ["0x0000010000034d78"]  # the earlier broadcast stays
    assert s["reasons"]["0x0000010000034d7b"] == "先に放送" and s["reasons"]["0x0000010000034d78"] == "後の放送"
    assert client.bridge.store.title_summary("0x0000010000034d78") == SUMMARY

def test_a_group_spans_from_its_first_start_to_its_last_end(client):
    x = client.bridge.recorder.xsrs
    x.extra_titles = [make_title("0xa1", "サンプル物語", datetime(2026, 9, 14, 21, 0, tzinfo=JST), 3600),
                      make_title("0xa2", "サンプル物語", datetime(2026, 9, 14, 22, 0, tzinfo=JST), 1800)]
    g = next(g for g in client.get("/api/v1/titles/groups", headers=H).json() if g["name"] == "サンプル物語")
    assert g["earliest"].startswith("2026-09-14T21:00") and g["last_end"].startswith("2026-09-14T22:30")


def test_a_text_that_could_not_be_read_is_left_out_and_asked_for_again(client):
    x = client.bridge.recorder.xsrs
    x.detail_errors = {"0x0000010000034d78": XsrsError("X_GetTitleDetail", 503, None)}
    r = wait_job(client, client.post("/api/v1/titles/duplicates", headers=H).json()["id"])
    assert r["result"]["sets"] == [] and r["result"]["unread"] == 1
    assert client.bridge.store.title_summary("0x0000010000034d78") is None
    x.detail_errors = {}
    r = wait_job(client, client.post("/api/v1/titles/duplicates", headers=H).json()["id"])
    assert len(r["result"]["sets"]) == 1 and r["result"]["unread"] == 0


def test_a_recording_the_recorder_no_longer_has_leaves_the_list(client):
    client.bridge.recorder.xsrs.detail_errors = {"0x0000010000034d78": XsrsError("X_GetTitleDetail", 500, "820")}
    r = wait_job(client, client.post("/api/v1/titles/duplicates", headers=H).json()["id"])
    assert r["result"]["sets"] == [] and r["result"]["unread"] == 0
    assert client.bridge.titles_cache is None


def test_texts_saved_blank_by_an_earlier_version_are_cleared_once(client):
    store = client.bridge.store
    store.set_title_summary("0x1", "")
    store.set_title_summary("0x2", "読めた本文")
    store.clear_blank_summaries_once()
    assert store.title_summary("0x1") is None and store.title_summary("0x2") == "読めた本文"
    store.set_title_summary("0x1", "")  # read and really empty
    store.clear_blank_summaries_once()
    assert store.title_summary("0x1") == ""


def test_bulk_protect_job(client):
    job = client.post("/api/v1/titles/protect", headers=H, json={"ids": ["0x0000010000034d78", "0x0000010000034d79", "0x1"], "protected": True})
    assert job.status_code == 202
    r = wait_job(client, job.json()["id"])
    assert r["result"]["changed"] == ["0x0000010000034d78"] and r["done"] == 3 and r["error"] is None
    assert [(x["id"], x["reason"]) for x in r["result"]["skipped"]] == [("0x0000010000034d79", "unchanged"), ("0x1", "not found")]
    assert client.bridge.recorder.xsrs.title_updates[-1] == ("0x0000010000034d78", {"titleProtectFlag": "1"})

def test_duplicates_keep_protected_partway_and_better_quality(client):
    x = client.bridge.recorder.xsrs
    t0 = datetime(2026, 9, 1, 21, 0, tzinfo=JST)
    x.extra_titles = [
        # same programme three times: the protected copy must be kept even though it aired last
        make_title("0xa1", "ドラマＡ　第３話", t0), make_title("0xa2", "ドラマＡ　第３話[再]", t0 + timedelta(days=3)),
        make_title("0xa3", "ドラマＡ　第３話", t0 + timedelta(days=7), protected=True),
        # partly watched copy wins over the earlier untouched one
        make_title("0xb1", "ドラマＢ　第１話", t0), make_title("0xb2", "ドラマＢ　第１話", t0 + timedelta(days=1), is_new=False, resume_sec=600),
        # same start, different quality: DR is kept, LSR suggested
        make_title("0xc1", "ドラマＣ", t0, quality_code=240, size_mb=500), make_title("0xc2", "ドラマＣ", t0, quality_code=100, size_mb=5000),
        # same title but a daily show whose descriptions differ: not duplicates
        make_title("0xd1", "朝の番組", t0), make_title("0xd2", "朝の番組", t0 + timedelta(days=1)),
        # same title, clearly different length: not duplicates
        make_title("0xe1", "スペシャル", t0, duration=3600), make_title("0xe2", "スペシャル", t0 + timedelta(days=1), duration=7200),
    ]
    x.summaries = {"0xd1": "月曜のあらすじ", "0xd2": "火曜のあらすじ", "0xc1": "", "0xc2": ""}
    job = client.post("/api/v1/titles/duplicates", headers=H).json()
    r = wait_job(client, job["id"])
    sets = {s["title"][:4]: s for s in r["result"]["sets"]}
    assert set(sets) == {"ドラマＡ", "ドラマＢ", "ドラマＣ", "録画した"}
    a = sets["ドラマＡ"]
    assert a["keep"] == "0xa3" and a["reasons"]["0xa3"] == "保護中" and sorted(a["suggest_delete"]) == ["0xa1", "0xa2"]
    b = sets["ドラマＢ"]
    assert b["keep"] == "0xb2" and b["reasons"]["0xb2"] == "視聴途中" and b["suggest_delete"] == ["0xb1"]
    c = sets["ドラマＣ"]
    assert c["keep"] == "0xc2" and c["reasons"]["0xc2"] == "高画質" and c["reasons"]["0xc1"] == "低画質" and c["confidence"] == "low"
    from bdzbridge.recorder.xsrs import RecordedTitle  # noqa: F401

def test_a_text_the_programme_carries_every_time_does_not_confirm_a_copy(client):
    x = client.bridge.recorder.xsrs
    t0 = datetime(2026, 9, 1, 6, 0, tzinfo=JST)
    daily = "体を動かすサンプル体操。今日も元気に、腕を大きく回しましょう。"
    night = "深夜に届ける架空のサンプル番組、今夜のテーマは旅と音楽。"
    x.extra_titles = [
        make_title("0xa1", "サンプル体操", t0, duration=180), make_title("0xa2", "サンプル体操[字]", t0 + timedelta(days=1), duration=180),
        make_title("0xb1", "ミニアニメ　サンプルくん", t0, duration=300), make_title("0xb2", "ミニアニメ　サンプルくん", t0 + timedelta(days=2), duration=300),
        make_title("0xc1", "深夜のサンプル", t0), make_title("0xc2", "深夜のサンプル", t0 + timedelta(days=7)),
    ]
    x.summaries = {"0xa1": daily, "0xa2": daily, "0xb1": "サンプルくんの毎日。", "0xb2": "サンプルくんの毎日。",
                   "0xc1": night, "0xc2": night}
    day = datetime(2026, 9, 14, 6, 0, tzinfo=JST)
    client.bridge.store.replace_services("bs", [Service(101, "ＢＳサンプル", [
        # the same text on two mornings: the programme's own, not an episode's
        Program(101, 1, day, day + timedelta(minutes=3), "サンプル体操[字]", daily, ""),
        Program(101, 2, day + timedelta(days=1), day + timedelta(days=1, minutes=3), "サンプル体操", daily, ""),
        # twice in one night, either side of midnight: one broadcast day, so it says nothing of the kind
        Program(101, 3, day.replace(hour=23, minute=30), day.replace(hour=23, minute=59), "深夜のサンプル", night, ""),
        Program(101, 4, day + timedelta(hours=19, minutes=30), day + timedelta(hours=20), "深夜のサンプル", night, ""),
    ])])
    r = wait_job(client, client.post("/api/v1/titles/duplicates", headers=H).json()["id"])
    confidence = {s["items"][0]["id"][:3]: s["confidence"] for s in r["result"]["sets"]}
    assert confidence["0xa"] == "boilerplate"  # the guide repeats it
    assert confidence["0xb"] == "boilerplate"  # under twenty characters
    assert confidence["0xc"] == "high"
    assert confidence["0x0"] == "high"  # the fake recorder's own pair, whose title the guide does not have

def test_bulk_unprotect_job(client):
    job = client.post("/api/v1/titles/protect", headers=H, json={"ids": ["0x0000010000034d79", "0x0000010000034d78"], "protected": False}).json()
    r = wait_job(client, job["id"])
    assert r["result"]["changed"] == ["0x0000010000034d79"] and [x["reason"] for x in r["result"]["skipped"]] == ["unchanged"]
    assert client.bridge.recorder.xsrs.title_updates[-1] == ("0x0000010000034d79", {"titleProtectFlag": "0"})


def test_cancelling_a_job_stops_after_the_current_item(client):
    x = client.bridge.recorder.xsrs
    t0 = datetime(2026, 9, 1, 21, 0, tzinfo=JST)
    x.extra_titles = [make_title(f"0x{i:x}", f"番組{i}", t0 + timedelta(days=i)) for i in range(10, 16)]
    x.delay = 0.05
    ids = [t.id for t in x.extra_titles]
    job = client.post("/api/v1/titles/delete", headers=H, json={"ids": ids}).json()
    time.sleep(0.12)
    r = client.post(f"/api/v1/jobs/{job['id']}/cancel", headers=H).json()
    assert r["cancelled"] is True
    r = wait_job(client, job["id"])
    assert r["cancelled"] and r["finished"] and 0 < r["done"] < len(ids) and r["error"] is None
    assert r["result"]["deleted"] == ids[:r["done"]] and x.deleted == set(ids[:r["done"]])
    assert client.post(f"/api/v1/jobs/{job['id']}/cancel", headers=H).json()["done"] == r["done"]  # cancelling twice is harmless


def test_job_list_shows_running_then_finished(client):
    x = client.bridge.recorder.xsrs
    x.delay = 0.05
    running = client.post("/api/v1/titles/delete", headers=H, json={"ids": ["0x0000010000034d7a"]}).json()
    listed = client.get("/api/v1/jobs", headers=H).json()
    assert listed[0]["id"] == running["id"] and listed[0]["finished"] is False
    wait_job(client, running["id"])
    listed = client.get("/api/v1/jobs", headers=H).json()
    assert listed[0]["id"] == running["id"] and listed[0]["finished"] is True


def test_bulk_delete_skips_a_title_the_recorder_did_not_answer_for(client, monkeypatch):
    x = client.bridge.recorder.xsrs
    real = x.delete_title

    async def flaky(title_id):
        if title_id == "0x0000010000034d78":
            raise httpx.ReadTimeout("")
        await real(title_id)

    monkeypatch.setattr(x, "delete_title", flaky)
    job = client.post("/api/v1/titles/delete", headers=H, json={"ids": ["0x0000010000034d78", "0x0000010000034d7b"]}).json()
    r = wait_job(client, job["id"])
    assert r["error"] is None and r["result"]["deleted"] == ["0x0000010000034d7b"]
    assert r["result"]["skipped"] == [{"id": "0x0000010000034d78", "reason": "ReadTimeout"}]


def test_job_failure_names_a_silent_exception(client, monkeypatch):
    async def gone():
        raise TimeoutError  # str() of this is empty

    monkeypatch.setattr(client.bridge.recorder.xsrs, "list_titles_all", gone)
    client.bridge.titles_cache = None
    job = client.post("/api/v1/titles/delete", headers=H, json={"ids": ["0x0000010000034d78"]}).json()
    assert wait_job(client, job["id"])["error"] == "TimeoutError"


def usb_title(tid, start=datetime(2026, 9, 12, 12, 0, tzinfo=JST), **kw):
    return make_title(tid, "USBの番組", start, destination="USBHDD", **kw)


def test_the_list_has_both_disks_newest_first(client):
    x = client.bridge.recorder.xsrs
    x.usb, x.usb_titles = usb_disk(), [usb_title("0x0002000000000001")]
    ids = [(t["id"], t["destination"]) for t in client.get("/api/v1/titles", headers=H).json()]
    assert ids[2] == ("0x0002000000000001", "USBHDD") and len(ids) == 5
    only = client.get("/api/v1/titles", headers=H, params={"destination": "USBHDD"}).json()
    assert [t["id"] for t in only] == ["0x0002000000000001"]


def test_a_read_of_the_usb_disk_that_fails_costs_nothing_of_the_list(client):
    x = client.bridge.recorder.xsrs
    x.usb, x.usb_titles = usb_disk(), [usb_title("0x0002000000000001")]
    assert len(client.get("/api/v1/titles", headers=H).json()) == 5
    x.usb_titles_error = XsrsError("X_GetTitleList", 500, "501")
    assert len(client.get("/api/v1/titles", headers=H, params={"refresh": True}).json()) == 5  # the same disk: its rows stay
    x.usb = usb_disk(name="別のディスク", registered="2026-02-02T03:04:05+0900")
    assert len(client.get("/api/v1/titles", headers=H, params={"refresh": True}).json()) == 4  # another disk: they do not


def test_a_disk_that_takes_no_recordings_is_not_listed(client):
    x = client.bridge.recorder.xsrs
    x.usb, x.usb_titles = usb_disk(mounted=False), [usb_title("0x0002000000000001")]
    assert len(client.get("/api/v1/titles", headers=H).json()) == 4


USB_ROW = "0x0002000000000001"


def on_usb(client, **kw):
    x = client.bridge.recorder.xsrs
    x.usb, x.usb_titles = usb_disk(), [usb_title(USB_ROW, **kw)]
    client.get("/api/v1/titles", headers=H)
    return x


def test_nothing_is_written_to_a_usb_row_while_it_records(client):
    x = on_usb(client, recording=True)
    r = client.patch(f"/api/v1/titles/{USB_ROW}", headers=H, json={"protected": True})
    assert r.status_code == 409 and r.json()["detail"].startswith("録画中のため保護も削除もできません")
    assert client.delete(f"/api/v1/titles/{USB_ROW}", headers=H).status_code == 409
    r = client.post(f"/api/v1/titles/{USB_ROW}/play", headers=H)
    assert r.status_code == 409 and r.json()["detail"].startswith("録画中のため再生できません")
    assert not getattr(x, "title_updates", [])


def test_nothing_is_written_to_a_row_of_a_disk_no_longer_in_the_slot(client):
    x = on_usb(client)
    x.usb = usb_disk(name="別のディスク", registered="2026-02-02T03:04:05+0900")
    r = client.patch(f"/api/v1/titles/{USB_ROW}", headers=H, json={"protected": True})
    assert r.status_code == 409 and r.json()["detail"].startswith("録画先のディスクが変わったため")
    assert client.bridge.titles_cache is None  # the list is to be read again


def test_a_usb_row_on_its_disk_is_written_to(client):
    x = on_usb(client)
    assert client.patch(f"/api/v1/titles/{USB_ROW}", headers=H, json={"protected": True}).status_code == 200
    assert x.title_updates[-1][0] == USB_ROW


def test_a_bulk_job_stops_at_a_disk_that_changed(client):
    x = on_usb(client)
    x.usb = None
    client.bridge.usb_none_since = 0.0  # no disk, and said long enough ago to be believed
    ids = [USB_ROW, "0x0000010000034d7a"]
    r = wait_job(client, client.post("/api/v1/titles/delete", headers=H, json={"ids": ids}).json()["id"])
    assert r["result"]["deleted"] == [] and [s["id"] for s in r["result"]["skipped"]] == ids
    assert all(s["reason"].startswith("録画先のディスクが変わったため") for s in r["result"]["skipped"])


def test_a_bulk_job_passes_over_a_usb_row_still_recording(client):
    on_usb(client, recording=True)
    ids = [USB_ROW, "0x0000010000034d7a"]
    r = wait_job(client, client.post("/api/v1/titles/delete", headers=H, json={"ids": ids}).json()["id"])
    assert r["result"]["deleted"] == ["0x0000010000034d7a"] and [s["id"] for s in r["result"]["skipped"]] == [USB_ROW]


def test_duplicates_leave_out_a_usb_row_still_recording_and_keep_texts_with_their_disk(client):
    x = client.bridge.recorder.xsrs
    x.usb, x.usb_titles = usb_disk(), [make_title("0x0002000000000001", "同じ番組", datetime(2026, 9, 1, 12, 0, tzinfo=JST), destination="USBHDD"),
                                       make_title("0x0002000000000002", "同じ番組", datetime(2026, 9, 2, 12, 0, tzinfo=JST), destination="USBHDD"),
                                       make_title("0x0002000000000003", "同じ番組", datetime(2026, 9, 3, 12, 0, tzinfo=JST), destination="USBHDD", recording=True)]
    r = wait_job(client, client.post("/api/v1/titles/duplicates", headers=H).json()["id"])
    assert {t["id"] for s in r["result"]["sets"] for t in s["items"] if t["destination"] == "USBHDD"} == {"0x0002000000000001", "0x0002000000000002"}
    assert client.bridge.store.title_summary("2026-01-02T03:04:05+0900:0x0002000000000001") == SUMMARY
    assert client.bridge.store.title_summary("0x0002000000000001") is None


def test_a_write_to_a_row_of_a_disk_that_changed_says_so(client):
    sentence = "録画先のディスクが変わったため、この操作は行っていません。一覧を読み直してから、もう一度お試しください"
    for write in (lambda: client.patch(f"/api/v1/titles/{USB_ROW}", headers=H, json={"protected": True}),
                  lambda: client.delete(f"/api/v1/titles/{USB_ROW}", headers=H),
                  lambda: client.post(f"/api/v1/titles/{USB_ROW}/play", headers=H)):
        x = on_usb(client)
        x.usb = usb_disk(name="別のディスク", registered="2026-02-02T03:04:05+0900")
        r = write()
        assert (r.status_code, r.json()["detail"]) == (409, sentence)


ON_HDD = "0x0000010000034d7a"


def test_a_recording_the_recorder_does_not_hold_is_a_404_and_any_other_error_a_502(client):
    x = client.bridge.recorder.xsrs
    writes = (("play_control", "X_PlayControlTitle", ("701", "803"),
               lambda: client.post(f"/api/v1/titles/{ON_HDD}/play", headers=H)),
              ("update_title", "X_UpdateTitle", ("701", "803"),
               lambda: client.patch(f"/api/v1/titles/{ON_HDD}", headers=H, json={"protected": True})),
              ("delete_title", "X_DeleteTitle", ("701", "803", "820"),
               lambda: client.delete(f"/api/v1/titles/{ON_HDD}", headers=H)))
    for method, action, gone, write in writes:
        for code in (*gone, "402"):
            error = XsrsError(action, 500, code)
            setattr(x, method, raising(error))
            r = write()
            assert (action, code, r.status_code, r.json()["detail"]) == \
                (action, code, 404 if code in gone else 502, error.explanation)
    for code in ("701", "803", "820", "402"):
        error = XsrsError("X_GetTitleDetail", 500, code)
        x.detail_errors = {ON_HDD: error}
        r = client.get(f"/api/v1/titles/{ON_HDD}", headers=H)
        assert (code, r.status_code, r.json()["detail"]) == (code, 502 if code == "402" else 404, error.explanation)


def test_a_protected_recording_the_recorder_refuses_to_delete_is_a_409(client):
    error = XsrsError("X_DeleteTitle", 500, "877")
    client.bridge.recorder.xsrs.delete_title = raising(error)
    r = client.delete(f"/api/v1/titles/{ON_HDD}", headers=H)
    assert (r.status_code, r.json()["detail"]) == (409, error.explanation)


def test_a_recorders_error_at_its_playback_is_a_bad_gateway_in_its_own_words(client):
    error = XsrsError("X_GetPlayStatus", 500, "501")
    client.bridge.recorder.xsrs.play_status = raising(error)
    r = client.post("/api/v1/recorder/playback", headers=H, json={"operation": "stop"})
    assert (r.status_code, r.json()["detail"]) == (502, error.explanation)


def test_the_groups_answer_every_field(client):
    assert client.get("/api/v1/titles/groups", headers=H).json()[0] == {
        "key": "録画したドラマ", "name": "録画したドラマ", "count": 3, "size_mb": 12676,
        "latest": "2026-09-13T21:00:00+09:00", "earliest": "2026-09-10T15:00:00+09:00",
        "last_end": "2026-09-13T22:09:08+09:00", "protected_count": 1, "new_count": 1}


def test_a_finished_duplicate_scan_answers_its_sets_alike_wherever_the_job_is_read(client):
    t0 = datetime(2026, 9, 1, 21, 0, tzinfo=JST)
    client.bridge.recorder.xsrs.extra_titles = [make_title("0xa1", "ドラマＡ", t0),
                                                make_title("0xa2", "ドラマＡ[再]", t0 + timedelta(days=7))]
    job_id = client.post("/api/v1/titles/duplicates", headers=H).json()["id"]
    r = wait_job(client, job_id)
    assert set(r["result"]) == {"sets", "unread"}
    a = next(s for s in r["result"]["sets"] if s["title"] == "ドラマＡ")
    assert {k: v for k, v in a.items() if k != "items"} == {
        "title": "ドラマＡ", "confidence": "high", "size_mb": 2000, "keep": "0xa1", "suggest_delete": ["0xa2"],
        "reasons": {"0xa1": "先に放送", "0xa2": "後の放送"}}
    assert [i["id"] for i in a["items"]] == ["0xa1", "0xa2"]
    assert a["items"][0] == {
        "id": "0xa1", "title": "ドラマＡ", "start": "2026-09-01T21:00:00+09:00", "duration_sec": 1800,
        "broadcasting": "td", "service_id": 1024, "service_name": "ＮＨＫ総合１・東京", "quality": "SR",
        "protected": False, "is_new": True, "recording": False, "destination": "HDD", "size_mb": 1000,
        "dlna_id": "V_161", "genres": [{"level1": 3, "level2": 0, "label": "ドラマ", "label2": "国内ドラマ"}],
        "series": "ドラマa", "last_played": None, "resume_sec": None, "watch_state": "unwatched"}
    assert next(j for j in client.get("/api/v1/jobs", headers=H).json() if j["id"] == job_id) == r
    assert client.post(f"/api/v1/jobs/{job_id}/cancel", headers=H).json() == r


def test_a_recorders_error_at_a_read_is_a_bad_gateway_too(client):
    x = client.bridge.recorder.xsrs
    error = XsrsError("X_GetPlayStatus", 503, None)
    x.play_status = raising(error)
    r = client.get("/api/v1/recorder/playback", headers=H)
    assert (r.status_code, r.json()["detail"]) == (502, error.explanation)
    error = XsrsError("X_GetTitleList", 500, "501")
    x.list_titles_all = raising(error)
    for path in ("/api/v1/titles", "/api/v1/titles/groups"):
        r = client.get(path, headers=H)
        assert (path, r.status_code, r.json()["detail"]) == (path, 502, error.explanation)


def test_a_write_whose_read_of_the_list_fails_is_a_bad_gateway_too(client):
    error = XsrsError("X_GetTitleList", 500, "501")
    client.bridge.recorder.xsrs.list_titles_all = raising(error)
    for method, path, body in (("PATCH", f"/api/v1/titles/{ON_HDD}", {"protected": True}),
                               ("DELETE", f"/api/v1/titles/{ON_HDD}", None),
                               ("POST", f"/api/v1/titles/{ON_HDD}/play", None)):
        r = client.request(method, path, headers=H, json=body)
        assert (method, r.status_code, r.json()["detail"]) == (method, 502, error.explanation)
