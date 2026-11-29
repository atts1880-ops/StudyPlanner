import { DAY_MINUTES, MINUTE_MS, formatDate, parseBeijing } from './BeijingTime';

/** Calendar-day difference in Beijing, independent of device timezone and deadline clock time. */
export function countdownDays(deadline: number, nowMs: number): number {
  const today = parseBeijing(formatDate(Math.floor(nowMs / MINUTE_MS)), '00:00');
  const target = parseBeijing(formatDate(deadline), '00:00');
  return Math.round((target - today) / DAY_MINUTES);
}
