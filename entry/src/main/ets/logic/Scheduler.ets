import { PlanLockReason, UnscheduledReason } from '../model/PlannerModels';
import type {
  Availability, Course, PlanLockWarning, PlanResult, ScheduledTask, Task, TimeRange
} from '../model/PlannerModels';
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

function getLockReason(segment: ScheduledTask, task: Task | undefined, alreadyLocked: number,
  nowMinute: number, courses: Course[], free: TimeRange[]): PlanLockReason | null {
  if (task === undefined) {
    return PlanLockReason.TaskUnavailable;
  }
  if (segment.start < nowMinute) {
    return PlanLockReason.Past;
  }
  if (segment.end > task.deadline) {
    return PlanLockReason.AfterDeadline;
  }
  if (courses.some((course: Course): boolean => segment.start < course.end && course.start < segment.end)) {
    return PlanLockReason.CourseConflict;
  }
  if (!free.some((slot: TimeRange): boolean => slot.start <= segment.start && segment.end <= slot.end)) {
    return PlanLockReason.OutsideAvailability;
  }
  const duration = segment.end - segment.start;
  const remaining = (task.remainingMinutes ?? task.durationMinutes) - alreadyLocked;
  if (duration <= 0 || duration > remaining || (task.allowSplit !== true && duration !== remaining)) {
    return PlanLockReason.RemainingChanged;
  }
  return null;
}

function findAllocation(free: TimeRange[], task: Task, remaining: number): TimeRange[] {
  for (const slot of free) {
    const finish = slot.start + remaining;
    if (finish <= Math.min(slot.end, task.deadline)) {
      return [{ start: slot.start, end: finish }];
    }
  }
  if (task.allowSplit !== true) {
    return [];
  }

  const segments: TimeRange[] = [];
  for (const slot of free) {
    const finish = Math.min(slot.start + remaining, slot.end, task.deadline);
    if (finish <= slot.start) {
      break;
    }
    segments.push({ start: slot.start, end: finish });
    remaining -= finish - slot.start;
    if (remaining === 0) {
      return segments;
    }
  }
  return [];
}

/** weekStart is Monday midnight in Unix minutes. now is Unix milliseconds. */
export function generatePlan(courses: Course[], tasks: Task[], availability: Availability[],
  weekStart: number, now: number, previousPlan: PlanResult | null = null): PlanResult {
  const nowMinute = Math.ceil(now / MINUTE_MS);
  const windowStart = Math.max(weekStart, nowMinute);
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

  const lockedMinutes: Map<number, number> = new Map<number, number>();
  if (previousPlan !== null && previousPlan.weekStart === weekStart) {
    const warnings: PlanLockWarning[] = [];
    const locks = previousPlan.scheduled.filter((segment: ScheduledTask): boolean => segment.locked === true);
    locks.sort((left: ScheduledTask, right: ScheduledTask): number => left.start - right.start);
    for (const segment of locks) {
      const task = ordered.find((candidate: Task): boolean => candidate.id === segment.taskId);
      const alreadyLocked = lockedMinutes.get(segment.taskId) ?? 0;
      const reason = getLockReason(segment, task, alreadyLocked, nowMinute, courses, free);
      if (reason !== null) {
        warnings.push({ taskId: segment.taskId, name: segment.name, durationMinutes: segment.durationMinutes,
          start: segment.start, end: segment.end, locked: true, reason: reason });
      } else if (task !== undefined) {
        const duration = segment.end - segment.start;
        result.scheduled.push({ taskId: task.id, name: task.name, durationMinutes: duration,
          start: segment.start, end: segment.end, locked: true });
        lockedMinutes.set(task.id, alreadyLocked + duration);
        free = subtractRange(free, segment);
      }
    }
    if (warnings.length > 0) {
      result.lockWarnings = warnings;
    }
  }

  for (const task of ordered) {
    const remaining = (task.remainingMinutes ?? task.durationMinutes) - (lockedMinutes.get(task.id) ?? 0);
    if (task.deadline * MINUTE_MS <= now) {
      result.unscheduled.push({
        taskId: task.id, name: task.name, durationMinutes: remaining, reason: UnscheduledReason.Overdue
      });
      continue;
    }

    if (remaining <= 0) {
      continue;
    }

    const segments = findAllocation(free, task, remaining);
    if (segments.length === 0) {
      result.unscheduled.push({ taskId: task.id, name: task.name, durationMinutes: remaining,
        reason: task.allowSplit === true ? UnscheduledReason.InsufficientTime : UnscheduledReason.NoContinuousSlot });
    }
    for (const segment of segments) {
      result.scheduled.push({ taskId: task.id, name: task.name, durationMinutes: segment.end - segment.start,
        start: segment.start, end: segment.end });
      free = subtractRange(free, segment);
    }
  }

  result.scheduled.sort((left: ScheduledTask, right: ScheduledTask): number => left.start - right.start);
  return result;
}
