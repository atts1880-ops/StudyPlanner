import type { Course, FocusSegment, PlannerSnapshot, ScheduledTask, Task } from '../model/PlannerModels';
import { DAY_MINUTES, MINUTE_MS, WEEK_MINUTES, startOfBeijingWeek } from './BeijingTime';

export interface TodaySummary {
  courses: Course[];
  scheduled: ScheduledTask[];
  upcoming: Task[];
  unscheduled: Task[];
  unscheduledMinutes: Map<number, number>;
  hasWeekPlan: boolean;
  stale: boolean;
}

export interface WeeklyReview {
  completed: Task[];
  lateCompleted: Task[];
  overdue: Task[];
  segments: FocusSegment[];
  totalMs: number;
}

export interface DailyFocus {
  dayStart: number;
  totalMs: number;
  segments: FocusSegment[];
}

function byDeadline(left: Task, right: Task): number {
  return left.deadline - right.deadline || right.priority - left.priority || left.id - right.id;
}

export function todaySummary(snapshot: PlannerSnapshot, nowMs: number): TodaySummary {
  const nowMinute = Math.floor(nowMs / MINUTE_MS);
  const week = startOfBeijingWeek(nowMinute);
  const day = week + Math.floor((nowMinute - week) / DAY_MINUTES) * DAY_MINUTES;
  const tomorrow = day + DAY_MINUTES;
  const pending = snapshot.tasks.filter((task: Task): boolean =>
    task.completedAt === null || task.completedAt === undefined).sort(byDeadline);
  const summary: TodaySummary = {
    courses: snapshot.courses.filter((course: Course): boolean => course.start < tomorrow && course.end > day)
      .sort((a: Course, b: Course): number => a.start - b.start || a.id - b.id),
    scheduled: [],
    upcoming: pending.filter((task: Task): boolean =>
      task.deadline * MINUTE_MS > nowMs && task.deadline * MINUTE_MS <= nowMs + 2 * DAY_MINUTES * MINUTE_MS),
    unscheduled: [], unscheduledMinutes: new Map<number, number>(), hasWeekPlan: false, stale: false
  };
  const plan = snapshot.plan;
  if (plan === null || plan.weekStart !== week) {
    return summary;
  }
  summary.hasWeekPlan = true;
  summary.stale = snapshot.planRevision !== snapshot.inputRevision;
  const pendingIds = new Set<number>();
  const scheduledIds = new Set<number>();
  for (const task of pending) {
    pendingIds.add(task.id);
  }
  for (const item of plan.scheduled) {
    scheduledIds.add(item.taskId);
    if (pendingIds.has(item.taskId) && item.start < tomorrow && item.end > day) {
      summary.scheduled.push(item);
    }
  }
  summary.scheduled.sort((a: ScheduledTask, b: ScheduledTask): number =>
    a.start - b.start || a.end - b.end || a.taskId - b.taskId);
  for (const item of plan.unscheduled) {
    if (pendingIds.has(item.taskId)) {
      summary.unscheduledMinutes.set(item.taskId, item.durationMinutes);
    }
  }
  summary.unscheduled = pending.filter((task: Task): boolean =>
    !scheduledIds.has(task.id) || summary.unscheduledMinutes.has(task.id));
  return summary;
}

export function weeklyReview(snapshot: PlannerSnapshot, nowMs: number): WeeklyReview {
  const week = startOfBeijingWeek(Math.floor(nowMs / MINUTE_MS));
  const weekStartMs = week * MINUTE_MS;
  const review: WeeklyReview = { completed: [], lateCompleted: [], overdue: [], segments: [], totalMs: 0 };
  for (const task of snapshot.tasks.concat(snapshot.archivedTasks)) {
    const done = task.completedAt;
    if (done !== undefined && done !== null && done <= nowMs) {
      if (done >= weekStartMs) {
        review.completed.push(task);
      }
      if (task.deadline >= week && task.deadline < week + WEEK_MINUTES && done > task.deadline * MINUTE_MS) {
        review.lateCompleted.push(task);
      }
    }
  }
  for (const task of snapshot.tasks) {
    if ((task.completedAt === undefined || task.completedAt === null) &&
      task.deadline >= week && task.deadline * MINUTE_MS <= nowMs) {
      review.overdue.push(task);
    }
  }
  review.completed.sort((a: Task, b: Task): number => (b.completedAt ?? 0) - (a.completedAt ?? 0) || a.id - b.id);
  review.lateCompleted.sort(byDeadline);
  review.overdue.sort(byDeadline);
  for (const segment of snapshot.focusSegments) {
    const start = Math.max(weekStartMs, segment.startMs);
    const end = Math.min(nowMs, segment.endMs ?? nowMs);
    if (end > start) {
      review.totalMs += end - start;
      review.segments.push({ sessionId: segment.sessionId, taskId: segment.taskId, startMs: start, endMs: end });
    }
  }
  review.segments.sort((a: FocusSegment, b: FocusSegment): number => b.startMs - a.startMs);
  return review;
}

export function dailyFocusTrend(review: WeeklyReview, nowMs: number): DailyFocus[] {
  const week = startOfBeijingWeek(Math.floor(nowMs / MINUTE_MS));
  const days: DailyFocus[] = [];
  for (let dayStart = week; dayStart < week + WEEK_MINUTES; dayStart += DAY_MINUTES) {
    const day: DailyFocus = { dayStart, totalMs: 0, segments: [] };
    const startMs = dayStart * MINUTE_MS;
    const endMs = (dayStart + DAY_MINUTES) * MINUTE_MS;
    for (const segment of review.segments) {
      const start = Math.max(startMs, segment.startMs);
      const end = Math.min(endMs, segment.endMs ?? nowMs);
      if (end > start) {
        day.totalMs += end - start;
        day.segments.push({ sessionId: segment.sessionId, taskId: segment.taskId, startMs: start, endMs: end });
      }
    }
    days.push(day);
  }
  return days;
}

export function focusElapsedMs(segments: FocusSegment[], sessionId: number, nowMs: number): number {
  let total = 0;
  for (const segment of segments) {
    if (segment.sessionId === sessionId) {
      total += Math.max(0, Math.min(nowMs, segment.endMs ?? nowMs) - segment.startMs);
    }
  }
  return total;
}

export function suggestedRemaining(initialMinutes: number, elapsedMs: number): number {
  return Math.max(0, initialMinutes - Math.floor(Math.max(0, elapsedMs) / MINUTE_MS));
}
