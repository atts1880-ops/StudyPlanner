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

export const DEFAULT_WEEKLY_GOAL_MINUTES: number = 300;
export const WEEKLY_GOAL_PRESETS: number[] = [180, 300, 480, 600];
const WEEKDAY_SHORT: string[] = ['一', '二', '三', '四', '五', '六', '日'];

export interface DailyStudyStat {
  segments: FocusSegment[];
  date: number;
  label: string;
  totalMs: number;
  isToday: boolean;
}

export interface TaskStudyStat {
  taskId: number;
  name: string;
  totalMs: number;
  ratio: number;
}

export interface WeeklyAnalytics {
  days: DailyStudyStat[];
  maxDayMs: number;
  taskStats: TaskStudyStat[];
  onTimeCompleted: number;
  dueTotal: number;
  onTimeRate: number;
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
  return weeklyReviewForWeek(snapshot, startOfBeijingWeek(Math.floor(nowMs / MINUTE_MS)), nowMs);
}

export function weeklyReviewForWeek(snapshot: PlannerSnapshot, weekStart: number, nowMs: number): WeeklyReview {
  const weekStartMs = weekStart * MINUTE_MS;
  const weekEnd = weekStart + WEEK_MINUTES;
  const weekEndMs = weekEnd * MINUTE_MS;
  const cutoffMs = Math.min(nowMs, weekEndMs);
  const review: WeeklyReview = { completed: [], lateCompleted: [], overdue: [], segments: [], totalMs: 0 };
  for (const task of snapshot.tasks.concat(snapshot.archivedTasks)) {
    const done = task.completedAt;
    if (done !== undefined && done !== null && done <= nowMs) {
      if (done >= weekStartMs && done < weekEndMs) {
        review.completed.push(task);
      }
      if (task.deadline >= weekStart && task.deadline < weekEnd && done > task.deadline * MINUTE_MS) {
        review.lateCompleted.push(task);
      }
    }
  }
  for (const task of snapshot.tasks) {
    if ((task.completedAt === undefined || task.completedAt === null) &&
      task.deadline >= weekStart && task.deadline < weekEnd && task.deadline * MINUTE_MS <= nowMs) {
      review.overdue.push(task);
    }
  }
  review.completed.sort((a: Task, b: Task): number => (b.completedAt ?? 0) - (a.completedAt ?? 0) || a.id - b.id);
  review.lateCompleted.sort(byDeadline);
  review.overdue.sort(byDeadline);
  for (const segment of snapshot.focusSegments) {
    const start = Math.max(weekStartMs, segment.startMs);
    const end = Math.min(cutoffMs, segment.endMs ?? nowMs);
    if (end > start) {
      review.totalMs += end - start;
      review.segments.push({ sessionId: segment.sessionId, taskId: segment.taskId, startMs: start, endMs: end });
    }
  }
  review.segments.sort((a: FocusSegment, b: FocusSegment): number => b.startMs - a.startMs);
  return review;
}

export function studyStreakDays(segments: FocusSegment[], nowMs: number): number {
  const nowMinute = Math.floor(nowMs / MINUTE_MS);
  const currentWeek = startOfBeijingWeek(nowMinute);
  const today = currentWeek + Math.floor((nowMinute - currentWeek) / DAY_MINUTES) * DAY_MINUTES;
  const activeDays = new Set<number>();
  const dayMs = DAY_MINUTES * MINUTE_MS;
  for (const segment of segments) {
    const start = segment.startMs;
    const end = Math.min(nowMs, segment.endMs ?? nowMs);
    if (end <= start) {
      continue;
    }
    const firstMinute = Math.floor(start / MINUTE_MS);
    const firstWeek = startOfBeijingWeek(firstMinute);
    let day = firstWeek + Math.floor((firstMinute - firstWeek) / DAY_MINUTES) * DAY_MINUTES;
    while (day * MINUTE_MS < end) {
      const nextDayMs = (day + DAY_MINUTES) * MINUTE_MS;
      if (Math.min(end, nextDayMs) > Math.max(start, day * MINUTE_MS)) {
        activeDays.add(day);
      }
      day += DAY_MINUTES;
      if (day * MINUTE_MS - start > 366 * dayMs) {
        break;
      }
    }
  }
  let cursor = activeDays.has(today) ? today : today - DAY_MINUTES;
  let streak = 0;
  while (activeDays.has(cursor)) {
    streak++;
    cursor -= DAY_MINUTES;
  }
  return streak;
}

export function weeklyAnalytics(snapshot: PlannerSnapshot, review: WeeklyReview,
  weekStart: number, nowMs: number): WeeklyAnalytics {
  const nowMinute = Math.floor(nowMs / MINUTE_MS);
  const currentWeek = startOfBeijingWeek(nowMinute);
  const today = currentWeek + Math.floor((nowMinute - currentWeek) / DAY_MINUTES) * DAY_MINUTES;
  const days: DailyStudyStat[] = [];
  let maxDayMs = 0;
  const trend = dailyFocusTrend(review, nowMs, weekStart);
  for (let index = 0; index < trend.length; index++) {
    const day = trend[index];
    maxDayMs = Math.max(maxDayMs, day.totalMs);
    days.push({ date: day.dayStart, label: WEEKDAY_SHORT[index], totalMs: day.totalMs,
      isToday: day.dayStart === today, segments: day.segments });
  }

  const byTask = new Map<number, number>();
  for (const segment of review.segments) {
    const duration = Math.max(0, (segment.endMs ?? nowMs) - segment.startMs);
    if (duration > 0) {
      byTask.set(segment.taskId, (byTask.get(segment.taskId) ?? 0) + duration);
    }
  }
  const allTasks = snapshot.tasks.concat(snapshot.archivedTasks);
  const taskStats: TaskStudyStat[] = [];
  byTask.forEach((totalMs: number, taskId: number): void => {
    const found = allTasks.find((task: Task): boolean => task.id === taskId);
    taskStats.push({
      taskId: taskId,
      name: found?.name ?? '已删除的任务',
      totalMs: totalMs,
      ratio: review.totalMs > 0 ? totalMs / review.totalMs : 0
    });
  });
  taskStats.sort((a: TaskStudyStat, b: TaskStudyStat): number => b.totalMs - a.totalMs || a.taskId - b.taskId);

  const weekEnd = weekStart + WEEK_MINUTES;
  let onTimeCompleted = 0;
  for (const task of allTasks) {
    const done = task.completedAt;
    if (done !== undefined && done !== null && done <= nowMs &&
      task.deadline >= weekStart && task.deadline < weekEnd && done <= task.deadline * MINUTE_MS) {
      onTimeCompleted++;
    }
  }
  const dueTotal = onTimeCompleted + review.lateCompleted.length + review.overdue.length;
  return {
    days: days,
    maxDayMs: maxDayMs,
    taskStats: taskStats,
    onTimeCompleted: onTimeCompleted,
    dueTotal: dueTotal,
    onTimeRate: dueTotal > 0 ? onTimeCompleted / dueTotal : 0
  };
}

export function dailyFocusTrend(review: WeeklyReview, nowMs: number,
  week: number = startOfBeijingWeek(Math.floor(nowMs / MINUTE_MS))): DailyFocus[] {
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

export const DEFAULT_POMODORO_MINUTES: number = 25;
export const POMODORO_PRESETS: number[] = [15, 25, 45];

export interface PomodoroProgress {
  targetMs: number;
  roundElapsedMs: number;
  remainingMs: number;
  ratio: number;
  completed: boolean;
}

export function pomodoroProgress(elapsedMs: number, targetMinutes: number, roundBaseMs: number = 0): PomodoroProgress {
  const targetMs = Math.max(1, targetMinutes) * MINUTE_MS;
  const roundElapsedMs = Math.max(0, elapsedMs - Math.max(0, roundBaseMs));
  const remainingMs = Math.max(0, targetMs - roundElapsedMs);
  const ratio = Math.min(1, roundElapsedMs / targetMs);
  return {
    targetMs: targetMs,
    roundElapsedMs: roundElapsedMs,
    remainingMs: remainingMs,
    ratio: ratio,
    completed: roundElapsedMs >= targetMs
  };
}
