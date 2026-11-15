export const MINUTE_MS: number = 60000;
export const DAY_MINUTES: number = 1440;
export const WEEK_MINUTES: number = 7 * DAY_MINUTES;
const BEIJING_OFFSET: number = 8 * 60;

// All persisted times are Unix minutes. UTC accessors on a shifted Date keep
// parsing, week boundaries and display independent of the device time zone.
export function parseBeijing(dateText: string, timeText: string): number {
  const date = dateText.trim();
  const time = timeText.trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !/^\d{2}:\d{2}$/.test(time)) {
    return NaN;
  }
  const year = Number(date.substring(0, 4));
  const month = Number(date.substring(5, 7));
  const day = Number(date.substring(8, 10));
  const hour = Number(time.substring(0, 2));
  const minute = Number(time.substring(3, 5));
  if (year < 1000 || month < 1 || month > 12 || day < 1 || day > 31 || hour > 23 || minute > 59) {
    return NaN;
  }
  const shifted = new Date(Date.UTC(year, month - 1, day, hour, minute));
  if (shifted.getUTCMonth() !== month - 1 || shifted.getUTCDate() !== day) {
    return NaN;
  }
  return shifted.getTime() / MINUTE_MS - BEIJING_OFFSET;
}

function shiftedDate(epochMinute: number): Date {
  return new Date((epochMinute + BEIJING_OFFSET) * MINUTE_MS);
}

function twoDigits(value: number): string {
  return value < 10 ? `0${value}` : `${value}`;
}

export function formatDate(epochMinute: number): string {
  const date = shiftedDate(epochMinute);
  return `${date.getUTCFullYear()}-${twoDigits(date.getUTCMonth() + 1)}-${twoDigits(date.getUTCDate())}`;
}

export function formatTime(epochMinute: number): string {
  const date = shiftedDate(epochMinute);
  return `${twoDigits(date.getUTCHours())}:${twoDigits(date.getUTCMinutes())}`;
}

export function startOfBeijingWeek(epochMinute: number): number {
  const date = shiftedDate(epochMinute);
  const daysFromMonday = (date.getUTCDay() + 6) % 7;
  const midnight = Math.floor((epochMinute + BEIJING_OFFSET) / DAY_MINUTES) * DAY_MINUTES - BEIJING_OFFSET;
  return midnight - daysFromMonday * DAY_MINUTES;
}

export function currentMinute(): number {
  return Math.floor(Date.now() / MINUTE_MS);
}
