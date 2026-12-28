export interface TimeRange {
  start: number;
  end: number;
}

export interface Course extends TimeRange {
  id: number;
  name: string;
  location: string;
  teacher?: string;
  colorIndex?: number;
}

export interface Availability extends TimeRange {
  id: number;
}

export enum Priority {
  Low = 1,
  Normal = 2,
  High = 3
}

export enum TaskCategory {
  Unclassified = 0,
  Assignment = 1,
  Review = 2
}

export interface Task {
  id: number;
  name: string;
  deadline: number;
  durationMinutes: number;
  priority: Priority;
  category?: TaskCategory;
  remainingMinutes?: number;
  allowSplit?: boolean;
  completedAt?: number | null;
  colorIndex?: number;
}

// Calendar and plan fields use Unix minutes. Focus and completion timestamps use Unix milliseconds.
export interface FocusTimerSettings {
  pomodoroMode: boolean;
  pomodoroMinutes: number;
}

export interface ActiveFocus extends FocusTimerSettings {
  id: number;
  taskId: number;
  startedAt: number;
  paused: boolean;
  initialRemaining: number;
  roundBaseMs: number;
  roundIndex: number;
}

export interface FocusSegment {
  sessionId: number;
  taskId: number;
  startMs: number;
  endMs: number | null;
}

export interface FocusStepItem {
  id: number;
  text: string;
  done: boolean;
}

export interface FocusPlanState {
  taskId: number;
  encouragement: string;
  steps: FocusStepItem[];
}

export interface ScheduledTask extends TimeRange {
  taskId: number;
  name: string;
  durationMinutes: number;
  locked?: boolean;
}

export enum UnscheduledReason {
  Overdue = 'overdue',
  NoContinuousSlot = 'no_continuous_slot',
  InsufficientTime = 'insufficient_time'
}

export interface UnscheduledTask {
  taskId: number;
  name: string;
  durationMinutes: number;
  reason: UnscheduledReason;
}

export enum PlanLockReason {
  TaskUnavailable,
  Past,
  CourseConflict,
  OutsideAvailability,
  AfterDeadline,
  RemainingChanged
}

export interface PlanLockWarning extends ScheduledTask {
  reason: PlanLockReason;
}

export interface PlanResult {
  weekStart: number;
  scheduled: ScheduledTask[];
  unscheduled: UnscheduledTask[];
  lockWarnings?: PlanLockWarning[];
}

export interface PlannerSnapshot {
  courses: Course[];
  tasks: Task[];
  archivedTasks: Task[];
  activeFocus: ActiveFocus | null;
  focusSegments: FocusSegment[];
  availability: Availability[];
  inputRevision: number;
  planRevision: number;
  planGeneration: number;
  plan: PlanResult | null;
  weeklyGoalMinutes?: number;
}

export enum RecordKind {
  Course,
  Task,
  Availability
}
