/**
 * Reminders for birthdays and events. The app stores them in chats/{chatId}/events (shared
 * with that chat) or users/{uid}/events (private), with the time of the next reminder in
 * remindAt. This is the only thing that moves remindAt on after a reminder.
 *
 * Keep the date rules in step with FamilyEvent.swift in the iOS app.
 */
import {randomUUID} from "node:crypto";
import {chatNotificationTag, type DeviceToken} from "./push";

/** A reminder this late (say, after an outage) is dropped instead of sent. */
export const MAX_REMINDER_DELAY_MS = 12 * 60 * 60 * 1000;

const HOUR_MS = 60 * 60 * 1000;
/** When reminders for whole days go out, in the event's time zone. */
const ALL_DAY_REMINDER_HOUR = 9;

export type Reminder = "hour" | "sameDay" | "day" | "week";

interface Day {
  year: number;
  month: number;
  day: number;
}

export interface FamilyEvent {
  kind: "birthday" | "event";
  title: string;
  /** Birthdays have no year. */
  date: {year?: number; month: number; day: number};
  time?: {hour: number; minute: number};
  timeZone: string;
  reminder: Reminder;
}

function isLeapYear(year: number): boolean {
  return (year % 4 === 0 && year % 100 !== 0) || year % 400 === 0;
}

function daysInMonth(year: number, month: number): number {
  return new Date(Date.UTC(year, month, 0)).getUTCDate();
}

function isTimeZone(value: unknown): value is string {
  if (typeof value !== "string" || value.length === 0) {
    return false;
  }
  try {
    new Intl.DateTimeFormat("en-US", {timeZone: value});
    return true;
  } catch {
    return false;
  }
}

/** undefined for a document that can't be reminded about. */
export function parseEvent(data: Record<string, unknown> | undefined): FamilyEvent | undefined {
  if (!data || typeof data.title !== "string" || typeof data.date !== "string" || !isTimeZone(data.timeZone)) {
    return undefined;
  }
  const {kind, reminder} = data;
  if (reminder !== "hour" && reminder !== "sameDay" && reminder !== "day" && reminder !== "week") {
    return undefined;
  }
  const common = {title: data.title, timeZone: data.timeZone, reminder} as const;
  if (kind === "birthday") {
    const match = /^(\d{2})-(\d{2})$/.exec(data.date);
    const [month, day] = match ? [Number(match[1]), Number(match[2])] : [0, 0];
    // 2024 has a February 29.
    if (month < 1 || month > 12 || day < 1 || day > daysInMonth(2024, month) || reminder === "hour") {
      return undefined;
    }
    return {...common, kind, date: {month, day}};
  }
  if (kind !== "event") {
    return undefined;
  }
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(data.date);
  const [year, month, day] = match ? [Number(match[1]), Number(match[2]), Number(match[3])] : [0, 0, 0];
  if (year < 2000 || month < 1 || month > 12 || day < 1 || day > daysInMonth(year, month)) {
    return undefined;
  }
  if (data.time === undefined) {
    return reminder === "hour" ? undefined : {...common, kind, date: {year, month, day}};
  }
  const time = typeof data.time === "string" ? /^([01]\d|2[0-3]):([0-5]\d)$/.exec(data.time) : null;
  if (!time || reminder === "sameDay") {
    return undefined;
  }
  return {...common, kind, date: {year, month, day}, time: {hour: Number(time[1]), minute: Number(time[2])}};
}

function localParts(at: Date, timeZone: string): Day & {hour: number; minute: number; second: number} {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone, hourCycle: "h23",
    year: "numeric", month: "numeric", day: "numeric", hour: "numeric", minute: "numeric", second: "numeric",
  }).formatToParts(at);
  const get = (type: string) => Number(parts.find((part) => part.type === type)?.value);
  return {
    year: get("year"), month: get("month"), day: get("day"),
    hour: get("hour"), minute: get("minute"), second: get("second"),
  };
}

/** The moment a clock in `timeZone` shows this. `day` may be out of range (0 is the day before the 1st). */
export function zonedTime(day: Day, hour: number, minute: number, timeZone: string): Date {
  const wanted = Date.UTC(day.year, day.month - 1, day.day, hour, minute);
  const offset = (at: number) => {
    const local = localParts(new Date(at), timeZone);
    return Date.UTC(local.year, local.month - 1, local.day, local.hour, local.minute, local.second) - at;
  };
  // Twice, because the first offset can be from the other side of a clock change.
  const guess = wanted - offset(wanted);
  return new Date(wanted - offset(guess));
}

/** February 29 is celebrated on February 28 in other years. */
function dayInYear(event: FamilyEvent, year: number): Day {
  const {month, day} = event.date;
  return {year, month, day: month === 2 && day === 29 && !isLeapYear(year) ? 28 : day};
}

function reminderTime(event: FamilyEvent, on: Day): Date {
  const daysBefore = event.reminder === "week" ? 7 : event.reminder === "day" ? 1 : 0;
  const day = {...on, day: on.day - daysBefore};
  if (!event.time) {
    return zonedTime(day, ALL_DAY_REMINDER_HOUR, 0, event.timeZone);
  }
  const at = zonedTime(day, event.time.hour, event.time.minute, event.timeZone);
  return event.reminder === "hour" ? new Date(at.getTime() - HOUR_MS) : at;
}

/** The first birthday reminder after `after`. Events happen once, so they have no next one. */
export function nextReminder(event: FamilyEvent, after: Date): Date | undefined {
  if (event.kind !== "birthday") {
    return undefined;
  }
  const {year} = localParts(after, event.timeZone);
  // Up to two years on: a reminder a week before January 3 is in the year before.
  return [year, year + 1, year + 2]
    .map((candidate) => reminderTime(event, dayInYear(event, candidate)))
    .find((at) => at > after);
}

/** The day the reminder is about, counting from when it was due. */
function occurrence(event: FamilyEvent, due: Date): Day {
  if (event.date.year !== undefined) {
    return {...event.date, year: event.date.year};
  }
  const today = localParts(due, event.timeZone);
  const thisYear = dayInYear(event, today.year);
  const isPast = thisYear.month < today.month || (thisYear.month === today.month && thisYear.day < today.day);
  return isPast ? dayInYear(event, today.year + 1) : thisYear;
}

/** What to send at `now` for a reminder that was due at `due`; undefined when it's too late. */
export function reminderCopy(
  event: FamilyEvent,
  due: Date,
  now: Date,
): {title: string; body: string} | undefined {
  if (now.getTime() - due.getTime() > MAX_REMINDER_DELAY_MS) {
    return undefined;
  }
  const on = occurrence(event, due);
  const today = localParts(now, event.timeZone);
  const onUtc = Date.UTC(on.year, on.month - 1, on.day);
  const daysAway = Math.round((onUtc - Date.UTC(today.year, today.month - 1, today.day)) / (24 * HOUR_MS));
  const start = event.time && zonedTime(on, event.time.hour, event.time.minute, event.timeZone);
  if (daysAway < 0 || (start && start <= now)) {
    return undefined;
  }
  const date = new Intl.DateTimeFormat("en-US", {
    timeZone: "UTC", weekday: "long", month: "long", day: "numeric",
  }).format(onUtc);
  const day = daysAway === 0 ? "Today" : daysAway === 1 ? "Tomorrow" : date;
  // With the zone, because the people reminded may be in another one.
  const time = start && new Intl.DateTimeFormat("en-US", {
    timeZone: event.timeZone, hour: "numeric", minute: "2-digit", timeZoneName: "short",
  }).format(start).replace(/\u202f/g, " ");
  return {
    title: event.kind === "birthday" ? `${event.title}'s birthday` : event.title,
    body: time ? `${day} at ${time}` : day,
  };
}

/** Where an events document lives: shared with a chat, or one person's own. */
export function eventOwner(path: string): {chatId: string} | {uid: string} | undefined {
  const [collection, id, events, eventId, ...rest] = path.split("/");
  if (!id || events !== "events" || !eventId || rest.length > 0) {
    return undefined;
  }
  return collection === "chats" ? {chatId: id} : collection === "users" ? {uid: id} : undefined;
}

/**
 * One message per device, for reminders and requests to join. Leaves the badge alone.
 * Tapping it opens the chat, if it has one.
 */
export function buildReminderMessages(
  devices: DeviceToken[],
  copy: {title: string; body: string},
  chatId: string | undefined,
  type = "eventReminder",
) {
  // Opening the chat clears what has this tag. Event reminders stay: the chat doesn't show them.
  const tag = chatId && type !== "eventReminder" ? {tag: chatNotificationTag(chatId, undefined, randomUUID())} : {};
  return devices.map(({token}) => ({
    token,
    notification: copy,
    data: {type, ...(chatId ? {chatId} : {})},
    android: {priority: "high" as const, notification: {channelId: "messages", sound: "default", ...tag}},
    apns: {payload: {aps: {alert: copy, sound: "default"}}},
  }));
}
