import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {
  buildReminderMessages,
  eventOwner,
  nextReminder,
  parseEvent,
  reminderCopy,
  zonedTime,
  type FamilyEvent,
} from "../src/events";

const DENVER = "America/Denver";

function parsed(data: Record<string, unknown>): FamilyEvent {
  const event = parseEvent({timeZone: DENVER, reminder: "day", ...data});
  assert.ok(event);
  return event;
}

const birthday = (date: string, reminder = "day") => parsed({kind: "birthday", title: "Grandma", date, reminder});
const dinner = (reminder: string, time?: string) => parsed({
  kind: "event", title: "Dinner", date: "2027-01-05", reminder, ...(time ? {time} : {}),
});

describe("parseEvent", () => {
  it("rejects what can't be reminded about", () => {
    const good = {kind: "birthday", title: "Grandma", date: "02-29", timeZone: DENVER, reminder: "day"};
    assert.ok(parseEvent(good));
    for (const bad of [
      {date: "02-30"}, {date: "2020-02-03"}, {timeZone: "Mars/Base"}, {timeZone: ""}, {reminder: "never"},
      {reminder: "hour"}, {kind: "party"}, {kind: "event", date: "2027-02-29"}, {title: 1},
      {kind: "event", date: "2027-02-03", time: "25:00"},
    ]) {
      assert.equal(parseEvent({...good, ...bad}), undefined, JSON.stringify(bad));
    }
    assert.equal(parseEvent(undefined), undefined);
  });
});

describe("zonedTime", () => {
  it("follows clock changes and rolls over months", () => {
    assert.equal(zonedTime({year: 2027, month: 1, day: 5}, 9, 0, DENVER).toISOString(), "2027-01-05T16:00:00.000Z");
    assert.equal(zonedTime({year: 2027, month: 7, day: 5}, 9, 0, DENVER).toISOString(), "2027-07-05T15:00:00.000Z");
    // The day clocks go forward, and the one they go back.
    assert.equal(zonedTime({year: 2027, month: 3, day: 14}, 9, 0, DENVER).toISOString(), "2027-03-14T15:00:00.000Z");
    assert.equal(zonedTime({year: 2027, month: 11, day: 7}, 9, 0, DENVER).toISOString(), "2027-11-07T16:00:00.000Z");
    assert.equal(zonedTime({year: 2027, month: 1, day: 0}, 9, 0, "UTC").toISOString(), "2026-12-31T09:00:00.000Z");
  });
});

describe("nextReminder", () => {
  const next = (event: FamilyEvent, after: string) => nextReminder(event, new Date(after))?.toISOString();

  it("moves a birthday to next year once its reminder is due", () => {
    assert.equal(next(birthday("06-10"), "2027-06-09T14:59:00Z"), "2027-06-09T15:00:00.000Z");
    assert.equal(next(birthday("06-10"), "2027-06-09T15:00:00Z"), "2028-06-09T15:00:00.000Z");
  });

  it("handles reminders in the year before", () => {
    assert.equal(next(birthday("01-03", "week"), "2026-12-26T00:00:00Z"), "2026-12-27T16:00:00.000Z");
    assert.equal(next(birthday("01-03", "week"), "2026-12-27T16:00:00Z"), "2027-12-27T16:00:00.000Z");
  });

  it("uses February 28 for February 29 in other years", () => {
    assert.equal(next(birthday("02-29", "sameDay"), "2027-01-01T00:00:00Z"), "2027-02-28T16:00:00.000Z");
    assert.equal(next(birthday("02-29", "sameDay"), "2028-01-01T00:00:00Z"), "2028-02-29T16:00:00.000Z");
  });

  it("has none for events", () => {
    assert.equal(next(dinner("day"), "2026-01-01T00:00:00Z"), undefined);
  });
});

describe("reminderCopy", () => {
  const copy = (event: FamilyEvent, due: string, now = due) => reminderCopy(event, new Date(due), new Date(now));

  it("says whose birthday it is and when", () => {
    assert.deepEqual(copy(birthday("06-10"), "2027-06-09T15:00:00Z"), {title: "Grandma's birthday", body: "Tomorrow"});
    assert.equal(copy(birthday("06-10", "sameDay"), "2027-06-10T15:00:00Z")?.body, "Today");
    assert.equal(copy(birthday("01-03", "week"), "2026-12-27T16:00:00Z")?.body, "Sunday, January 3");
    assert.equal(copy(birthday("02-29"), "2027-02-27T16:00:00Z")?.body, "Tomorrow");
  });

  it("gives an event's time with its zone", () => {
    assert.deepEqual(copy(dinner("hour", "18:30"), "2027-01-06T00:30:00Z"), {
      title: "Dinner", body: "Today at 6:30 PM MST",
    });
    assert.equal(copy(dinner("day", "18:30"), "2027-01-05T01:30:00Z")?.body, "Tomorrow at 6:30 PM MST");
    assert.equal(copy(dinner("week"), "2026-12-29T16:00:00Z")?.body, "Tuesday, January 5");
  });

  it("sends nothing long after it was due, or once the event started", () => {
    assert.ok(copy(birthday("06-10"), "2027-06-09T15:00:00Z", "2027-06-09T23:00:00Z"));
    assert.equal(copy(birthday("06-10"), "2027-06-09T15:00:00Z", "2027-06-10T15:00:00Z"), undefined);
    assert.equal(copy(dinner("hour", "18:30"), "2027-01-06T00:30:00Z", "2027-01-06T01:31:00Z"), undefined);
  });
});

describe("reminder messages", () => {
  it("knows who an event belongs to", () => {
    assert.deepEqual(eventOwner("chats/c1/events/e1"), {chatId: "c1"});
    assert.deepEqual(eventOwner("users/u1/events/e1"), {uid: "u1"});
    assert.equal(eventOwner("other/u1/events/e1"), undefined);
    assert.equal(eventOwner("events/e1"), undefined);
  });

  it("opens the chat of a shared one, and leaves the badge alone", () => {
    const devices = [{uid: "u1", deviceId: "d", token: "t"}];
    const copy = {title: "Grandma's birthday", body: "Tomorrow"};
    const [shared] = buildReminderMessages(devices, copy, "c1");
    assert.deepEqual(shared.data, {type: "eventReminder", chatId: "c1"});
    assert.equal("badge" in shared.apns.payload.aps, false);
    // The Android app clears notifications with this tag when the chat opens, which reminders outlive.
    assert.equal("tag" in shared.android.notification, false);
    const [request] = buildReminderMessages(devices, copy, "c1", "joinRequest");
    assert.match((request.android.notification as {tag?: string}).tag ?? "", /^chat\/c1\/-\/.+/);
    assert.deepEqual(buildReminderMessages(devices, copy, undefined)[0].data, {type: "eventReminder"});
  });
});
