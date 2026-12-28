import { Priority, TaskCategory } from '../model/PlannerModels';
import type { PlannerSnapshot, PlanResult, Task, TimeRange, UnscheduledTask } from '../model/PlannerModels';
import { DAY_MINUTES, MINUTE_MS, WEEK_MINUTES, formatDate, formatTime, parseBeijing } from './BeijingTime';
import { weekStudyWindows } from './FreeTime';
import { finishSchedule, prepareSchedule } from './Scheduler';

interface TaskInfo {
  n: number;
  name: string;
  hours: number;
  deadline: string;
  priority: number;
  split: boolean;
}

interface PlanInput {
  monday: string;
  preferences: string;
  tasks: TaskInfo[];
  free: string[];
}

interface NewTaskProposal {
  n: number;
  name: string;
  minutes?: number | null;
  deadline?: string | null;
  priority?: string | null;
  split?: boolean | null;
}

interface Proposal {
  n: number;
  day: number;
  start: string;
  minutes: number;
}

interface PlanAnswer {
  newTasks?: NewTaskProposal[];
  slots: Proposal[];
}

interface ParsedAnswer {
  newTasks: Task[];
  suggestions: Map<number, TimeRange[]>;
}

export interface PlanQuery {
  payload: string;
  ids: number[];
  week: number;
  revision: number;
  generation: number;
}

export interface SmartPreview {
  plan: PlanResult;
  summary: string;
  newTasks: Task[];
}

const MAX_NEW_TASKS: number = 12;

export function buildPlanQuery(snapshot: PlannerSnapshot, week: number, now: number, preferences: string): PlanQuery {
  const state = prepareSchedule(snapshot.courses, snapshot.tasks, weekStudyWindows(week), week, now, snapshot.plan, true);
  const ids: number[] = [];
  const tasks: TaskInfo[] = [];
  const free = state.free.map((slot: TimeRange): string =>
    String(1 + Math.floor((slot.start - week) / DAY_MINUTES)) + ' ' + formatTime(slot.start) + '-' + formatTime(slot.end));
  if (free.length === 0) {
    throw new Error('这周已没有可用的整点小时段，请切换到其他周。');
  }
  for (const task of state.ordered) {
    const minutes = (task.remainingMinutes ?? task.durationMinutes) - (state.lockedMinutes.get(task.id) ?? 0);
    if (minutes <= 0 || task.deadline <= state.free[0].start) {
      continue;
    }
    ids.push(task.id);
    tasks.push({ n: ids.length, name: task.name, hours: Math.ceil(minutes / 60), priority: task.priority,
      deadline: formatDate(task.deadline) + ' ' + formatTime(task.deadline), split: task.allowSplit === true });
    if (ids.length === 24) {
      break;
    }
  }
  const text = preferences.trim();
  if (ids.length === 0 && text === '') {
    throw new Error('没有需要排程的任务，请检查截止时间和已锁定的安排。');
  }
  const input: PlanInput = { monday: formatDate(week), preferences: text, tasks: tasks, free: free };
  return { payload: JSON.stringify(input), ids: ids, week: week,
    revision: snapshot.inputRevision, generation: snapshot.planGeneration };
}

function normalizeStart(text: string): string {
  const trimmed = text.trim();
  const match = trimmed.match(/^(\d{1,2}):(\d{2})$/);
  if (match === null) {
    return trimmed;
  }
  return (match[1].length === 1 ? '0' + match[1] : match[1]) + ':' + match[2];
}

function parseDeadline(value: string | null | undefined, week: number, nowMinute: number): number {
  const fallback = week + WEEK_MINUTES - 1;
  if (typeof value !== 'string') {
    return fallback;
  }
  const trimmed = value.trim();
  if (trimmed === '') {
    return fallback;
  }
  const parts = trimmed.split(/\s+/);
  const datePart = parts[0];
  const timePart = parts.length >= 2 ? normalizeStart(parts[1]) : '23:59';
  const parsed = parseBeijing(datePart, timePart);
  return Number.isFinite(parsed) && parsed > nowMinute ? parsed : fallback;
}

function parsePriority(value: string | null | undefined): Priority {
  if (value === '高') {
    return Priority.High;
  }
  if (value === '低') {
    return Priority.Low;
  }
  return Priority.Normal;
}

function parseAnswer(snapshot: PlannerSnapshot, query: PlanQuery, now: number, response: string): ParsedAnswer {
  let answer: PlanAnswer;
  const warning = '千问未返回有效时段，请重试或使用本地排程。';
  try {
    answer = JSON.parse(response) as PlanAnswer;
  } catch {
    throw new Error(warning);
  }
  if (!answer || !Array.isArray(answer.slots) || answer.slots.length > 96) {
    throw new Error(warning);
  }

  const numberToId = new Map<number, number>();
  for (let i = 0; i < query.ids.length; i++) {
    numberToId.set(i + 1, query.ids[i]);
  }

  const newTasks: Task[] = [];
  const nowMinute = Math.ceil(now / MINUTE_MS);
  const existingByName = new Map<string, number>();
  for (const task of snapshot.tasks) {
    if (task.completedAt == null) {
      const key = task.name.trim().toLowerCase();
      if (!existingByName.has(key)) {
        existingByName.set(key, task.id);
      }
    }
  }
  const addedNames = new Set<string>();

  if (Array.isArray(answer.newTasks)) {
    for (const item of answer.newTasks) {
      if (newTasks.length >= MAX_NEW_TASKS) {
        break;
      }
      if (!item || !Number.isInteger(item.n) || item.n < 1 || numberToId.has(item.n) ||
        typeof item.name !== 'string') {
        continue;
      }
      const name = item.name.trim();
      if (name.length === 0 || name.length > 100) {
        continue;
      }
      const key = name.toLowerCase();
      const existingId = existingByName.get(key);
      if (existingId !== undefined) {
        numberToId.set(item.n, existingId);
        continue;
      }
      if (addedNames.has(key)) {
        continue;
      }
      addedNames.add(key);
      const minutes = typeof item.minutes === 'number' && Number.isInteger(item.minutes) &&
        item.minutes >= 1 && item.minutes <= 1440 ? item.minutes : 60;
      const tempId = -(newTasks.length + 1);
      const draft: Task = {
        id: tempId,
        name: name,
        deadline: parseDeadline(item.deadline, query.week, nowMinute),
        durationMinutes: minutes,
        remainingMinutes: minutes,
        priority: parsePriority(item.priority),
        category: TaskCategory.Unclassified,
        colorIndex: 0
      };
      if (item.split === true) {
        draft.allowSplit = true;
      }
      newTasks.push(draft);
      numberToId.set(item.n, tempId);
    }
  }

  const suggestions = new Map<number, TimeRange[]>();
  for (const item of answer.slots) {
    if (!item || !Number.isInteger(item.n) || !numberToId.has(item.n) ||
      !Number.isInteger(item.day) || item.day < 1 || item.day > 7 || typeof item.start !== 'string' ||
      item.minutes !== 60) {
      continue;
    }
    const start = parseBeijing(formatDate(query.week + (item.day - 1) * DAY_MINUTES), normalizeStart(item.start));
    if (!Number.isFinite(start) || start % 60 !== 0) {
      continue;
    }
    const taskId = numberToId.get(item.n) as number;
    const slots: TimeRange[] = suggestions.get(taskId) ?? [];
    if (!slots.some((existing: TimeRange): boolean => existing.start === start && existing.end === start + item.minutes)) {
      slots.push({ start: start, end: start + item.minutes });
    }
    suggestions.set(taskId, slots);
  }
  return { newTasks: newTasks, suggestions: suggestions };
}

export function smartPreview(snapshot: PlannerSnapshot, week: number, now: number, query: PlanQuery,
  response: string): SmartPreview {
  if (week !== query.week || snapshot.inputRevision !== query.revision || snapshot.planGeneration !== query.generation) {
    throw new Error('周次、任务或计划已变更，请重新排程。');
  }
  const parsed = parseAnswer(snapshot, query, now, response);
  if (query.ids.length === 0 && parsed.newTasks.length === 0) {
    throw new Error('未识别到可排程的任务，请先添加学习任务或在偏好中写明要安排的任务。');
  }
  const allTasks = snapshot.tasks.concat(parsed.newTasks);
  const windows = weekStudyWindows(week);
  const state = prepareSchedule(snapshot.courses, allTasks, windows, week, now, snapshot.plan, true);
  const plan = finishSchedule(state, now, parsed.suggestions);
  const newTaskPrefix = parsed.newTasks.length > 0 ?
    '已识别 ' + parsed.newTasks.length + ' 项新任务（确认保存后同步加入学习任务）。' : '';
  if (state.accepted.size === 0) {
    return { plan: plan, newTasks: parsed.newTasks,
      summary: newTaskPrefix + '没有可采用的 AI 时段，已生成整点本地预览。' };
  }
  // Do not trade a previously schedulable task for a soft time preference.
  if (plan.unscheduled.length > 0) {
    const local = finishSchedule(prepareSchedule(snapshot.courses, allTasks, windows, week, now,
      snapshot.plan, true), now);
    const missed = new Set<number>(local.unscheduled.map((task: UnscheduledTask): number => task.taskId));
    if (plan.unscheduled.some((task: UnscheduledTask): boolean => !missed.has(task.taskId))) {
      return { plan: local, newTasks: parsed.newTasks,
        summary: newTaskPrefix + 'AI 建议会挤掉原本能安排的任务，已改用本地整点预览。' };
    }
  }
  return { plan: plan, newTasks: parsed.newTasks,
    summary: newTaskPrefix + '已采纳 ' + state.accepted.size + ' 项 AI 建议，其余按本地规则处理。请核对偏好和时间。' };
}
