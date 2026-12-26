import { DAY_MINUTES, MINUTE_MS } from './BeijingTime';

export function isTaskReminderLead(leadMinutes: number): boolean {
  return leadMinutes === 60 || leadMinutes === DAY_MINUTES;
}

export function taskReminderIsFuture(deadline: number, leadMinutes: number, nowMs: number): boolean {
  return isTaskReminderLead(leadMinutes) && Number.isFinite(deadline) && Number.isFinite(nowMs)
    && (deadline - leadMinutes) * MINUTE_MS > nowMs;
}
