import { UnscheduledReason } from '../model/PlannerModels';
import type { PlanResult, ScheduledTask, Task, TimeRange, UnscheduledTask } from '../model/PlannerModels';
import { MINUTE_MS } from './BeijingTime';

export interface PlanTimeChange {
  taskId: number;
  name: string;
  before: TimeRange[];
  after: TimeRange[];
}

function appendTimes(groups: Map<number, PlanTimeChange>, scheduled: ScheduledTask[], isNewPlan: boolean): void {
  for (const item of scheduled) {
    let change = groups.get(item.taskId);
    if (change === undefined) {
      change = { taskId: item.taskId, name: item.name, before: [], after: [] };
      groups.set(item.taskId, change);
    }
    const range: TimeRange = { start: item.start, end: item.end };
    if (isNewPlan) {
      change.name = item.name;
      change.after.push(range);
    } else {
      change.before.push(range);
    }
  }
}

function byTime(left: TimeRange, right: TimeRange): number {
  return left.start - right.start || left.end - right.end;
}

export function comparePlanTimes(previous: PlanResult | null, next: PlanResult): PlanTimeChange[] {
  if (previous === null || previous.weekStart !== next.weekStart) {
    return [];
  }
  const groups = new Map<number, PlanTimeChange>();
  appendTimes(groups, previous.scheduled, false);
  appendTimes(groups, next.scheduled, true);

  const changes: PlanTimeChange[] = [];
  groups.forEach((change: PlanTimeChange): void => {
    change.before.sort(byTime);
    change.after.sort(byTime);
    if (change.before.length !== change.after.length ||
      change.before.some((range: TimeRange, index: number): boolean => byTime(range, change.after[index]) !== 0)) {
      changes.push(change);
    }
  });
  return changes;
}

export function hasExpiredPlanPreview(plan: PlanResult, tasks: Task[], nowMs: number): boolean {
  return plan.scheduled.some((item: ScheduledTask): boolean => item.start * MINUTE_MS < nowMs) ||
    plan.unscheduled.some((item: UnscheduledTask): boolean => {
      if (item.reason === UnscheduledReason.Overdue) {
        return false;
      }
      const task = tasks.find((candidate: Task): boolean => candidate.id === item.taskId);
      return task !== undefined && task.deadline * MINUTE_MS <= nowMs;
    });
}
