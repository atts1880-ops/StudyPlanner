export interface TimeRange {
  start: number;
  end: number;
}

export interface Course extends TimeRange {
  id: number;
  name: string;
  location: string;
}

export interface Availability extends TimeRange {
  id: number;
}

export enum Priority {
  Low = 1,
  Normal = 2,
  High = 3
}

export interface Task {
  id: number;
  name: string;
  deadline: number;
  durationMinutes: number;
  priority: Priority;
}

export interface ScheduledTask extends TimeRange {
  taskId: number;
  name: string;
  durationMinutes: number;
}

export enum UnscheduledReason {
  Overdue = 'overdue',
  NoContinuousSlot = 'no_continuous_slot'
}

export interface UnscheduledTask {
  taskId: number;
  name: string;
  durationMinutes: number;
  reason: UnscheduledReason;
}

export interface PlanResult {
  weekStart: number;
  scheduled: ScheduledTask[];
  unscheduled: UnscheduledTask[];
}

export interface PlannerSnapshot {
  courses: Course[];
  tasks: Task[];
  availability: Availability[];
  inputRevision: number;
  planRevision: number;
  plan: PlanResult | null;
}

export enum RecordKind {
  Course,
  Task,
  Availability
}
