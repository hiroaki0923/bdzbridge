import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { conditionStillListed, diskChoices, fmtDateTime, fmtSpan, fmtTime, reservationAgain, RESERVATION_CHANGED, RESERVATION_NOT_LISTED, whyNotChanging } from '../src/api.js'

const row = (over = {}) => ({
  id: '0x1', broadcasting: 'td', service_id: 1024, event_id: 100, start: '2026-11-02T21:00:00+09:00',
  creator: '1100', created_by_app: false, ...over,
})

test('an id still on its programme is the reservation, though its start moved with the broadcast', () => {
  const now = row({ start: '2026-11-02T21:10:00+09:00' })
  assert.equal(reservationAgain([now], row()).row, now)
})

test('an id now on another programme is not written to', () => {
  assert.deepEqual(reservationAgain([row({ event_id: 101 })], row()), { why: RESERVATION_CHANGED })
  assert.deepEqual(reservationAgain([row({ service_id: 1025 })], row()), { why: RESERVATION_CHANGED })
})

test('a reservation made by its times is told by its start', () => {
  const held = row({ event_id: null })
  assert.deepEqual(reservationAgain([held], held).row, held)
  assert.deepEqual(reservationAgain([row({ event_id: null, start: '2026-11-09T21:00:00+09:00' })], held), { why: RESERVATION_CHANGED })
})

test('a reservation the recorder renumbered is found by its channel, start, programme and maker', () => {
  const renumbered = row({ id: '0x2' })
  assert.equal(reservationAgain([renumbered], row()).row, renumbered)
})

test('a row by another maker does not stand in for one deleted on the recorder', () => {
  const others = row({ id: '0x2', creator: '2200', created_by_app: true })
  assert.deepEqual(reservationAgain([others], row()), { why: RESERVATION_NOT_LISTED })
})

test('a row at the same time of another programme does not stand in', () => {
  assert.deepEqual(reservationAgain([row({ id: '0x2', event_id: 101 })], row()), { why: RESERVATION_NOT_LISTED })
})

test('a reservation an app made is not looked for once its id has gone', () => {
  const held = row({ creator: '2200', created_by_app: true })
  assert.deepEqual(reservationAgain([row({ id: '0x2', creator: '2200', created_by_app: true })], held), { why: RESERVATION_NOT_LISTED })
})

test('a reservation is not changed while it records or once it has ended', () => {
  const now = new Date('2026-11-02T21:00:00+09:00').getTime()
  assert.equal(whyNotChanging({ recording: false, end: '2026-11-02T21:30:00+09:00' }, now), '')
  assert.equal(whyNotChanging({ recording: true, end: '2026-11-02T21:30:00+09:00' }, now), '録画中の予約は変更できません。')
  assert.equal(whyNotChanging({ recording: false, end: '2026-11-02T21:00:00+09:00' }, now), '放送が終わった予約は変更できません。')
})

// The cases the server writes from its own rule, which the app's is held to as well (docs/port/xsrs.json).
const vectors = JSON.parse(readFileSync(new URL('../../docs/port/xsrs.json', import.meta.url), 'utf8'))

test('a reservation is not changed for the reasons the server and the app give, in their words', () => {
  const cases = vectors.why_not_changing.cases
  assert.ok(cases.length > 0)
  for (const c of cases) {
    assert.equal(whyNotChanging({ recording: c.recording, end: c.end }, new Date(c.now).getTime()), c.why ?? '', c.name)
  }
})

test('a condition is deleted only as the screen showed it', () => {
  const held = { id: '0x1', name: 'サンプル', keywords: ['サンプル'], excluded: [] }
  assert.equal(conditionStillListed([{ ...held }], held), true)
  assert.equal(conditionStillListed([{ ...held, keywords: ['別の語'] }], held), false)
  assert.equal(conditionStillListed([{ ...held, id: '0x2' }], held), false)
  assert.equal(conditionStillListed([], held), false)
})

test('a span leaves out the date of an end on the day it began', () => {
  const start = new Date(2026, 10, 2, 21, 0).toISOString()
  const sameDay = new Date(2026, 10, 2, 23, 30).toISOString()
  const nextDay = new Date(2026, 10, 3, 0, 30).toISOString()
  assert.equal(fmtSpan(start, sameDay), `${fmtDateTime(start)} 〜 ${fmtTime(sameDay)}`)
  assert.equal(fmtSpan(start, nextDay), `${fmtDateTime(start)} 〜 ${fmtDateTime(nextDay)}`)
})

test('the USB disk is offered while it takes recordings, and for a reservation on it', () => {
  const usb = { name: 'ＵＳＢ ＨＤＤ１', mounted: true, total_bytes: 1 }
  assert.deepEqual(diskChoices({}), [['HDD', 'HDD']])
  assert.deepEqual(diskChoices({ usb }), [['HDD', 'HDD'], ['USBHDD', 'ＵＳＢ ＨＤＤ１']])
  assert.deepEqual(diskChoices({ usb: { ...usb, mounted: false } }), [['HDD', 'HDD']])
  assert.deepEqual(diskChoices({}, 'USBHDD'), [['HDD', 'HDD'], ['USBHDD', 'USB HDD']])
})
