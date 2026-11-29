import { UnscheduledReason } from '../model/PlannerModels';
import type { Availability, Course, PlanResult, ScheduledTask, Task, TimeRange } from '../model/PlannerModels';
import { MINUTE_MS, WEEK_MINUTES } from './BeijingTime';

function mergeRanges(ranges: TimeRange[]): TimeRange[] {
  ranges.sort((left: TimeRange, right: TimeRange): number => left.start - right.start || left.end - right.end);
  const merged: TimeRange[] = [];
  for (const range of ranges) {
    const previous = merged[merged.length - 1];
    if (merged.length === 0 || range.start > previous.end) {
      merged.push(range);
    } else {
      previous.end = Math.max(previous.end, range.end);
    }
  }
  return merged;
}

function subtractRange(free: TimeRange[], blocked: TimeRange): TimeRange[] {
  const remaining: TimeRange[] = [];
  for (const slot of free) {
    if (blocked.end <= slot.start || blocked.start >= slot.end) {
      remaining.push(slot);
    } else {
      if (slot.start < blocked.start) {
        remaining.push({ start: slot.start, end: blocked.start });
      }
      if (blocked.end < slot.end) {
        remaining.push({ start: blocked.end, end: slot.end });
      }
    }
  }
  return remaining;
}

/** weekStart is Monday midnight in Unix minutes. now is Unix milliseconds. */
export function generatePlan(courses: Course[], tasks: Task[], availability: Availability[],
  weekStart: number, now: number): PlanResult {
  const windowStart = Math.max(weekStart, Math.ceil(now / MINUTE_MS));
  const windowEnd = weekStart + WEEK_MINUTES;
  const clipped: TimeRange[] = [];
  for (const range of availability) {
    const start = Math.max(windowStart, range.start);
    const end = Math.min(windowEnd, range.end);
    if (start < end) {
      clipped.push({ start: start, end: end });
    }
  }

  let free = mergeRanges(clipped);
  for (const course of courses) {
    free = subtractRange(free, course);
  }

  const result: PlanResult = { weekStart: weekStart, scheduled: [], unscheduled: [] };
  const ordered = tasks.filter((task: Task): boolean => task.completedAt === undefined || task.completedAt === null);
  ordered.sort((left: Task, right: Task): number =>
    left.deadline - right.deadline || right.priority - left.priority || left.id - right.id);
  for (const task of ordered) {
    const remaining: number = task.remainingMinutes ?? task.durationMinutes;
    if (task.deadline * MINUTE_MS <= now) {
      result.unscheduled.push({
        taskId: task.id, name: task.name, durationMinutes: remaining, reason: UnscheduledReason.Overdue
      });
      continue;
    }

    let allocated = false;
    for (let index = 0; index < free.length; index++) {
      const slot = free[index];
      const finish = slot.start + remaining;
      if (finish > Math.min(slot.end, task.deadline)) {
        continue;
      }
      result.scheduled.push({ taskId: task.id, name: task.name, durationMinutes: remaining,
        start: slot.start, end: finish });
      if (finish === slot.end) {
        free.splice(index, 1);
      } else {
        slot.start = finish;
      }
      allocated = true;
      break;
    }

    if (!allocated) {
      result.unscheduled.push({ taskId: task.id, name: task.name, durationMinutes: remaining,
        reason: UnscheduledReason.NoContinuousSlot });
    }
  }

  result.scheduled.sort((left: ScheduledTask, right: ScheduledTask): number => left.start - right.start);
  return result;
}
