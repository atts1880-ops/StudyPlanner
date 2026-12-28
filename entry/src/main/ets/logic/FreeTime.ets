import type { Availability, PlanResult, PlannerSnapshot, ScheduledTask, Task, TimeRange } from '../model/PlannerModels';
import { DAY_MINUTES, MINUTE_MS, startOfBeijingWeek } from './BeijingTime';

const START_MINUTE = 8 * 60;
const END_MINUTE = 21 * 60;
const SLOT_MINUTES = 60;

export interface ManualTaskOption {
  task: Task;
  minutes: number;
}

function studyWindow(day: number): TimeRange {
  return { start: day + START_MINUTE, end: day + END_MINUTE };
}

export function weekStudyWindows(week: number): Availability[] {
  const windows: Availability[] = [];
  for (let index = 0; index < 7; index++) {
    const range = studyWindow(week + index * DAY_MINUTES);
    windows.push({ id: index + 1, start: range.start, end: range.end });
  }
  return windows;
}

export function scheduledForWeek(snapshot: PlannerSnapshot, week: number, plan: PlanResult | null = snapshot.plan,
  extraTasks: Task[] = []): ScheduledTask[] {
  if (plan === null || plan.weekStart !== week) {
    return [];
  }
  return plan.scheduled.filter((segment: ScheduledTask): boolean =>
    snapshot.tasks.some((task: Task): boolean => task.id === segment.taskId && task.completedAt == null) ||
    extraTasks.some((task: Task): boolean => task.id === segment.taskId && task.completedAt == null));
}

function occupiedTime(snapshot: PlannerSnapshot, week: number): TimeRange[] {
  const courses: TimeRange[] = snapshot.courses.slice();
  return courses.concat(scheduledForWeek(snapshot, week));
}

function isUnoccupied(slot: TimeRange, occupied: TimeRange[]): boolean {
  return !occupied.some((item: TimeRange): boolean => slot.start < item.end && item.start < slot.end);
}

function isStudyHour(slot: TimeRange, week: number): boolean {
  if (!Number.isInteger(slot.start) || slot.end !== slot.start + SLOT_MINUTES ||
    startOfBeijingWeek(slot.start) !== week) {
    return false;
  }
  const day = week + Math.floor((slot.start - week) / DAY_MINUTES) * DAY_MINUTES;
  const range = studyWindow(day);
  return slot.start >= range.start && slot.end <= range.end && (slot.start - day) % SLOT_MINUTES === 0;
}

export function freeStudySlots(snapshot: PlannerSnapshot, week: number, day: number, nowMs: number,
  showPast: boolean = false): TimeRange[] {
  if (startOfBeijingWeek(day) !== week || (day - week) % DAY_MINUTES !== 0) {
    return [];
  }
  return availableHours(day, occupiedTime(snapshot, week), nowMs, showPast);
}

export function availableHours(day: number, occupied: TimeRange[], nowMs: number, showPast: boolean = false): TimeRange[] {
  const range = studyWindow(day);
  const slots: TimeRange[] = [];
  for (let start = range.start; start + SLOT_MINUTES <= range.end; start += SLOT_MINUTES) {
    const slot: TimeRange = { start: start, end: start + SLOT_MINUTES };
    if ((showPast || slot.start * MINUTE_MS >= nowMs) && isUnoccupied(slot, occupied)) {
      slots.push(slot);
    }
  }
  return slots;
}

export function unallocatedTasks(snapshot: PlannerSnapshot, week: number, nowMs: number): ManualTaskOption[] {
  const planned = new Map<number, number>();
  const nowMinute = Math.ceil(nowMs / MINUTE_MS);
  for (const item of scheduledForWeek(snapshot, week)) {
    if (item.end > nowMinute) {
      planned.set(item.taskId, (planned.get(item.taskId) ?? 0) + item.durationMinutes);
    }
  }
  return snapshot.tasks.filter((task: Task): boolean => task.completedAt == null)
    .map((task: Task): ManualTaskOption => ({
      task: task, minutes: (task.remainingMinutes ?? task.durationMinutes) - (planned.get(task.id) ?? 0)
    }))
    .filter((option: ManualTaskOption): boolean => option.minutes > 0)
    .sort((left: ManualTaskOption, right: ManualTaskOption): number =>
      left.task.deadline - right.task.deadline || right.task.priority - left.task.priority ||
      left.task.id - right.task.id);
}

export function tasksForFreeSlot(snapshot: PlannerSnapshot, week: number, slot: TimeRange,
  nowMs: number): ManualTaskOption[] {
  if (!isStudyHour(slot, week) || slot.start * MINUTE_MS < nowMs ||
    !isUnoccupied(slot, occupiedTime(snapshot, week))) {
    return [];
  }
  return unallocatedTasks(snapshot, week, nowMs).filter((option: ManualTaskOption): boolean =>
    slot.start + option.minutes <= Math.min(slot.end, option.task.deadline));
}

export function placeTaskInFreeSlot(snapshot: PlannerSnapshot, week: number, slot: TimeRange,
  taskId: number, nowMs: number): PlanResult {
  if (!isStudyHour(slot, week)) {
    throw new Error('请选择 08:00–21:00 内的整点一小时时段。');
  }
  const start = slot.start;
  if (start * MINUTE_MS < nowMs) {
    throw new Error('这段时间已开始，请选择下一段空闲时段。');
  }
  if (!isUnoccupied(slot, occupiedTime(snapshot, week))) {
    throw new Error('该时段已被课程或其他任务占用，请重新选择。');
  }
  const option = unallocatedTasks(snapshot, week, nowMs).find((item: ManualTaskOption): boolean => item.task.id === taskId);
  if (option === undefined) {
    throw new Error('该任务已完成或已有足够的安排，请重新选择任务。');
  }
  const end = start + option.minutes;
  if (end > slot.end) {
    throw new Error('任务超过 60 分钟，可在「安排」页使用自动排程。');
  }
  if (end > option.task.deadline) {
    throw new Error('任务无法在截止前完成，请选择更早的时段。');
  }
  const scheduled = scheduledForWeek(snapshot, week);
  scheduled.push({ taskId: taskId, name: option.task.name, start: start, end: end,
    durationMinutes: option.minutes, locked: true });
  scheduled.sort((left: ScheduledTask, right: ScheduledTask): number => left.start - right.start);
  const prior = snapshot.plan?.weekStart === week ? snapshot.plan : null;
  return { weekStart: week, scheduled: scheduled,
    unscheduled: prior?.unscheduled.filter((item): boolean => item.taskId !== taskId) ?? [] };
}
