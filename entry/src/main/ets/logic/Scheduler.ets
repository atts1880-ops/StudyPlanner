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
  nowMinute: number, courses: Course[], free: TimeRange[], hourly: boolean): PlanLockReason | null {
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
  // A saved AI hour may include a buffer, or be one hour of a longer continuous task.
  if (hourly && duration === 60 && segment.start % 60 === 0 && remaining > 0) {
    return null;
  }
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

export interface SchedulingState {
  free: TimeRange[];
  ordered: Task[];
  result: PlanResult;
  lockedMinutes: Map<number, number>;
  accepted: Set<number>;
  hourly: boolean;
}

// Both planners must see the same free intervals and the same validated locks.
export function prepareSchedule(courses: Course[], tasks: Task[], availability: Availability[],
  weekStart: number, now: number, previousPlan: PlanResult | null, hourly: boolean = false): SchedulingState {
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
      const reason = getLockReason(segment, task, alreadyLocked, nowMinute, courses, free, hourly);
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
  if (hourly) {
    // Clip after subtracting courses and locks. Even one busy minute invalidates the whole hour.
    const hours: TimeRange[] = [];
    for (const range of free) {
      for (let start = Math.ceil(range.start / 60) * 60; start + 60 <= range.end; start += 60) {
        hours.push({ start: start, end: start + 60 });
      }
    }
    free = hours;
  }
  return { free: free, ordered: ordered, result: result, lockedMinutes: lockedMinutes,
    accepted: new Set<number>(), hourly: hourly };
}

function selectHours(free: TimeRange[], task: Task, remaining: number, scheduled: ScheduledTask[],
  proposed?: TimeRange[]): TimeRange[] {
  const count = Math.ceil(remaining / 60);
  if (count <= 0 || (proposed !== undefined && proposed.length !== count)) {
    return [];
  }
  // Always use the device's verified slots, never create a segment from model-supplied time.
  const options = free.filter((slot: TimeRange): boolean => slot.end <= task.deadline &&
    (proposed === undefined || proposed.some((p: TimeRange): boolean => p.start === slot.start && p.end === slot.end)));
  if (options.length < count) {
    return [];
  }
  if (task.allowSplit) {
    return options.slice(0, count);
  }
  const locks = scheduled.filter((item: ScheduledTask): boolean => item.taskId === task.id && item.locked === true);
  // Non-splittable tasks must form one continuous run including any hours already locked.
  for (let i = 0; i + count <= options.length; i++) {
    const start = locks.length > 0 ? Math.min(options[i].start, locks[0].start) : options[i].start;
    const end = locks.length > 0 ? Math.max(options[i + count - 1].end, locks[locks.length - 1].end) :
      options[i + count - 1].end;
    if (end - start === (count + locks.length) * 60) {
      return options.slice(i, i + count);
    }
  }
  return [];
}

function reserveSuggestions(state: SchedulingState, suggestions: Map<number, TimeRange[]>): void {
  for (const task of state.ordered) {
    const ranges = suggestions.get(task.id);
    if (!ranges) {
      continue;
    }
    const remaining = (task.remainingMinutes ?? task.durationMinutes) - (state.lockedMinutes.get(task.id) ?? 0);
    const slots = selectHours(state.free, task, remaining, state.result.scheduled, ranges);
    if (slots.length === 0) {
      continue;
    }
    for (const slot of slots) {
      state.result.scheduled.push({ taskId: task.id, name: task.name, durationMinutes: 60,
        start: slot.start, end: slot.end });
      state.free = subtractRange(state.free, slot);
    }
    state.accepted.add(task.id);
  }
}

/** weekStart is Monday midnight in Unix minutes. now is Unix milliseconds. */
export function generatePlan(courses: Course[], tasks: Task[], availability: Availability[],
  weekStart: number, now: number, previousPlan: PlanResult | null = null): PlanResult {
  const state = prepareSchedule(courses, tasks, availability, weekStart, now, previousPlan);
  return finishSchedule(state, now);
}

// Consume a fresh state so that unplaced tasks still follow the normal scheduling rules.
export function finishSchedule(state: SchedulingState, now: number,
  suggestions: Map<number, TimeRange[]> = new Map<number, TimeRange[]>()): PlanResult {
  if (state.hourly && suggestions.size > 0) {
    reserveSuggestions(state, suggestions);
  }
  const result = state.result;
  const ordered = state.ordered;
  const lockedMinutes = state.lockedMinutes;
  let free = state.free;
  for (const task of ordered) {
    if (state.accepted.has(task.id)) {
      continue;
    }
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

    const segments = state.hourly ? selectHours(free, task, remaining, result.scheduled) :
      findAllocation(free, task, remaining);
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
