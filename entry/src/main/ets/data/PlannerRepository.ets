import type { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { WEEK_MINUTES } from '../logic/BeijingTime';
import { DEFAULT_POMODORO_MINUTES, pomodoroProgress } from '../logic/Workbench';
import { RecordKind, TaskCategory } from '../model/PlannerModels';
import type { ActiveFocus, Availability, Course, FocusSegment, FocusTimerSettings, PlanResult, PlannerSnapshot, Priority, ScheduledTask, Task,
  TimeRange, UnscheduledReason, UnscheduledTask } from '../model/PlannerModels';

const CREATE_PLAN_ITEMS = `CREATE TABLE IF NOT EXISTS plan_items (
  task_id INTEGER NOT NULL, name TEXT NOT NULL, duration INTEGER NOT NULL, row_order INTEGER NOT NULL,
  start_minute INTEGER, end_minute INTEGER, reason TEXT NOT NULL,
  locked INTEGER NOT NULL DEFAULT 0 CHECK (locked IN (0, 1)),
  CHECK ((reason = '' AND start_minute IS NOT NULL AND end_minute IS NOT NULL AND end_minute > start_minute)
      OR (reason IN ('overdue', 'no_continuous_slot', 'insufficient_time') AND start_minute IS NULL
        AND end_minute IS NULL AND locked = 0))
)`;

const SCHEMA: string[] = [
  `CREATE TABLE IF NOT EXISTS courses (
    id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, location TEXT NOT NULL,
    start_minute INTEGER NOT NULL, end_minute INTEGER NOT NULL CHECK (end_minute > start_minute)
  )`,
  `CREATE TABLE IF NOT EXISTS tasks (
    id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, deadline INTEGER NOT NULL,
    duration INTEGER NOT NULL CHECK (duration BETWEEN 1 AND 1440),
    priority INTEGER NOT NULL CHECK (priority BETWEEN 1 AND 3)
  )`,
  `CREATE TABLE IF NOT EXISTS availability (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    start_minute INTEGER NOT NULL, end_minute INTEGER NOT NULL CHECK (end_minute > start_minute)
  )`,
  `CREATE TABLE IF NOT EXISTS planner_state (
    id INTEGER PRIMARY KEY CHECK (id = 1), input_revision INTEGER NOT NULL,
    plan_week INTEGER, plan_revision INTEGER, plan_generation INTEGER NOT NULL DEFAULT 0
  )`,
  CREATE_PLAN_ITEMS,
  'INSERT OR IGNORE INTO planner_state (id, input_revision) VALUES (1, 0)',
  `CREATE TABLE IF NOT EXISTS focus_sessions (
    id INTEGER PRIMARY KEY AUTOINCREMENT, task_id INTEGER NOT NULL REFERENCES tasks(id),
    started_at INTEGER NOT NULL, initial_remaining INTEGER NOT NULL CHECK (initial_remaining BETWEEN 1 AND 1440),
    active_slot INTEGER UNIQUE CHECK (active_slot = 1), finished_at INTEGER,
    CHECK ((active_slot IS NULL) = (finished_at IS NOT NULL))
  )`,
  `CREATE TABLE IF NOT EXISTS focus_segments (
    id INTEGER PRIMARY KEY AUTOINCREMENT, session_id INTEGER NOT NULL REFERENCES focus_sessions(id),
    start_ms INTEGER NOT NULL, end_ms INTEGER CHECK (end_ms >= start_ms)
  )`,
  'CREATE TABLE IF NOT EXISTS imported_course_sets (set_key TEXT PRIMARY KEY NOT NULL)',
  'CREATE INDEX IF NOT EXISTS focus_segments_by_session ON focus_segments (session_id, start_ms)',
  'CREATE UNIQUE INDEX IF NOT EXISTS focus_single_open_segment ON focus_segments (session_id) WHERE end_ms IS NULL'
];

const COURSE_COLUMNS: string[] = [
  "teacher TEXT NOT NULL DEFAULT ''",
  'color_index INTEGER NOT NULL DEFAULT 0 CHECK (color_index BETWEEN 0 AND 7)'
];

const TASK_COLUMNS: string[] = [
  'category INTEGER NOT NULL DEFAULT 0 CHECK (category BETWEEN 0 AND 2)',
  'remaining_minutes INTEGER CHECK (remaining_minutes BETWEEN 0 AND 1440)',
  'completed_at INTEGER',
  'archived INTEGER NOT NULL DEFAULT 0 CHECK (archived IN (0, 1))',
  'color_index INTEGER NOT NULL DEFAULT 0 CHECK (color_index BETWEEN 0 AND 7)',
  'allow_split INTEGER NOT NULL DEFAULT 0 CHECK (allow_split IN (0, 1))'
];

const FOCUS_COLUMNS: string[] = [
  'pomodoro_mode INTEGER NOT NULL DEFAULT 1 CHECK (pomodoro_mode IN (0, 1))',
  'pomodoro_minutes INTEGER NOT NULL DEFAULT ' + DEFAULT_POMODORO_MINUTES +
    ' CHECK (pomodoro_minutes BETWEEN 1 AND 1440)',
  'round_base_ms INTEGER NOT NULL DEFAULT 0 CHECK (round_base_ms >= 0)',
  'round_index INTEGER NOT NULL DEFAULT 1 CHECK (round_index >= 1)'
];

const BUMP_REVISION = 'UPDATE planner_state SET input_revision = input_revision + 1 WHERE id = 1';
const INSERT_COURSE = `INSERT INTO courses (name, location, start_minute, end_minute, teacher, color_index)
  VALUES (?, ?, ?, ?, ?, ?)`;

interface PlanState {
  inputRevision: number;
  planRevision: number;
  planGeneration: number;
  weekStart: number | null;
  weeklyGoalMinutes: number;
}

export interface AvailabilityCopyResult {
  added: number;
  skipped: number;
}

export interface CourseRepeatResult {
  added: number;
  skipped: number;
}

export class PlannerStateError extends Error {}

export class PlannerRepository {
  // ArkData's beginTransaction/commit operate on the store. Keep async readers and writers
  // on this process in order, including repeated actions and a reopened repository.
  private static pending: Promise<void> = Promise.resolve();
  private store: relationalStore.RdbStore;

  private constructor(store: relationalStore.RdbStore) {
    this.store = store;
  }

  static async open(context: common.UIAbilityContext): Promise<PlannerRepository> {
    const store = await relationalStore.getRdbStore(context, {
      name: 'study_planner.db',
      securityLevel: relationalStore.SecurityLevel.S1
    });
    const repository = new PlannerRepository(store);
    await repository.transaction(async (): Promise<void> => {
      // ArkData can read PRAGMA metadata through another connection. Inspect the
      // committed schema first, before any CREATE/ALTER in this transaction.
      const courseColumns = await repository.readRows<string>('PRAGMA table_info(courses)',
        (row: relationalStore.ResultSet): string => row.getString(1));
      const columns = await repository.readRows<string>('PRAGMA table_info(tasks)',
        (row: relationalStore.ResultSet): string => row.getString(1));
      const stateColumns = await repository.readRows<string>('PRAGMA table_info(planner_state)',
        (row: relationalStore.ResultSet): string => row.getString(1));
      const planColumns = await repository.readRows<string>('PRAGMA table_info(plan_items)',
        (row: relationalStore.ResultSet): string => row.getString(1));
      const focusColumns = await repository.readRows<string>('PRAGMA table_info(focus_sessions)',
        (row: relationalStore.ResultSet): string => row.getString(1));
      for (const sql of SCHEMA) {
        await store.executeSql(sql);
      }
      for (const definition of COURSE_COLUMNS) {
        if (!courseColumns.includes(definition.split(' ')[0])) {
          await store.executeSql('ALTER TABLE courses ADD COLUMN ' + definition);
        }
      }
      for (const definition of TASK_COLUMNS) {
        if (!columns.includes(definition.split(' ')[0])) {
          await store.executeSql('ALTER TABLE tasks ADD COLUMN ' + definition);
        }
      }
      for (const definition of FOCUS_COLUMNS) {
        if (!focusColumns.includes(definition.split(' ')[0])) {
          await store.executeSql('ALTER TABLE focus_sessions ADD COLUMN ' + definition);
        }
      }
      if (!stateColumns.includes('weekly_goal_minutes')) {
        await store.executeSql(
          'ALTER TABLE planner_state ADD COLUMN weekly_goal_minutes INTEGER NOT NULL DEFAULT 300 CHECK (weekly_goal_minutes BETWEEN 30 AND 10080)');
      }
      if (stateColumns.length > 0 && !stateColumns.includes('plan_generation')) {
        await store.executeSql('ALTER TABLE planner_state ADD COLUMN plan_generation INTEGER NOT NULL DEFAULT 0');
      }
      if (planColumns.length > 0 && !planColumns.includes('locked')) {
        await store.executeSql('ALTER TABLE plan_items RENAME TO plan_items_legacy');
        await store.executeSql(CREATE_PLAN_ITEMS);
        await store.executeSql(`INSERT INTO plan_items (task_id, name, duration, row_order, start_minute, end_minute, reason)
          SELECT task_id, name, duration, row_order, start_minute, end_minute, reason FROM plan_items_legacy`);
        await store.executeSql('DROP TABLE plan_items_legacy');
      }
      await store.executeSql(`CREATE UNIQUE INDEX IF NOT EXISTS plan_scheduled_task_start
        ON plan_items (task_id, start_minute) WHERE reason = ''`);
      await store.executeSql(`CREATE UNIQUE INDEX IF NOT EXISTS plan_unscheduled_task
        ON plan_items (task_id) WHERE reason <> ''`);
    });
    return repository;
  }

  async load(): Promise<PlannerSnapshot> {
    return PlannerRepository.enqueue<PlannerSnapshot>(() => this.readSnapshot());
  }

  private async readSnapshot(): Promise<PlannerSnapshot> {
    const courses = await this.readRows<Course>(
      'SELECT id, name, location, start_minute, end_minute, teacher, color_index FROM courses ORDER BY start_minute, id',
      (row: relationalStore.ResultSet): Course => ({
        id: row.getLong(0), name: row.getString(1), location: row.getString(2),
        start: row.getLong(3), end: row.getLong(4), teacher: row.getString(5), colorIndex: row.getLong(6)
      })
    );
    const tasks = await this.readTasks(false);
    const archivedTasks = await this.readTasks(true);
    const availability = await this.readRows<Availability>(
      'SELECT id, start_minute, end_minute FROM availability ORDER BY start_minute, id',
      (row: relationalStore.ResultSet): Availability => ({ id: row.getLong(0), start: row.getLong(1), end: row.getLong(2) })
    );
    const state = await this.readState();
    const plan = state.weekStart === null ? null : await this.readPlan(state.weekStart);
    const activeFocus = await this.readActive();
    const focusSegments = await this.readRows<FocusSegment>(
      `SELECT s.session_id, f.task_id, s.start_ms, s.end_ms FROM focus_segments s
        JOIN focus_sessions f ON f.id = s.session_id ORDER BY s.start_ms, s.id`,
      (row: relationalStore.ResultSet): FocusSegment => ({
        sessionId: row.getLong(0), taskId: row.getLong(1), startMs: row.getLong(2),
        endMs: row.isColumnNull(3) ? null : row.getLong(3)
      }));
    return {
      courses: courses, tasks: tasks, archivedTasks: archivedTasks, availability: availability,
      activeFocus: activeFocus, focusSegments: focusSegments,
      inputRevision: state.inputRevision, planRevision: state.planRevision, planGeneration: state.planGeneration, plan: plan,
      weeklyGoalMinutes: state.weeklyGoalMinutes
    };
  }

  private async readTasks(archived: boolean): Promise<Task[]> {
    return this.readRows<Task>(
      `SELECT id, name, deadline, duration, priority, category, COALESCE(remaining_minutes, duration), completed_at,
        color_index, allow_split
        FROM tasks WHERE archived = ? ORDER BY deadline, priority DESC, id`,
      (row: relationalStore.ResultSet): Task => {
        const task: Task = {
          id: row.getLong(0), name: row.getString(1), deadline: row.getLong(2), durationMinutes: row.getLong(3),
          priority: row.getLong(4) as Priority, category: row.getLong(5) as TaskCategory, remainingMinutes: row.getLong(6),
          completedAt: row.isColumnNull(7) ? null : row.getLong(7), colorIndex: row.getLong(8)
        };
        if (row.getLong(9) === 1) {
          task.allowSplit = true;
        }
        return task;
      }, [archived ? 1 : 0]);
  }

  async saveCourse(course: Course): Promise<void> {
    const values: relationalStore.ValueType[] = [course.name, course.location, course.start, course.end];
    if (course.id === 0) {
      await this.writeInput(INSERT_COURSE, values.concat([course.teacher ?? '', course.colorIndex ?? 0]));
    } else {
      await this.writeInput(`UPDATE courses SET name = ?, location = ?, start_minute = ?, end_minute = ?,
        teacher = COALESCE(?, teacher), color_index = COALESCE(?, color_index) WHERE id = ?`,
        values.concat([course.teacher ?? null, course.colorIndex ?? null, course.id]));
    }
  }

  async saveRepeatedCourses(courses: Course[]): Promise<CourseRepeatResult> {
    return this.transaction<CourseRepeatResult>(async (): Promise<CourseRepeatResult> => {
      const result: CourseRepeatResult = { added: 0, skipped: 0 };
      for (const course of courses) {
        if (course.id !== 0 || course.name.trim() === '' || !Number.isInteger(course.start) ||
          !Number.isInteger(course.end) || course.end <= course.start) {
          throw new Error('课表中存在无效课程。');
        }
        const existing = await this.findMatchingCourseIds(course);
        if (existing.length > 0) {
          result.skipped++;
          continue;
        }
        await this.store.executeSql(INSERT_COURSE, [course.name, course.location, course.start, course.end,
          course.teacher ?? '', course.colorIndex ?? 0]);
        result.added++;
      }
      if (result.added > 0) {
        await this.store.executeSql(BUMP_REVISION);
      }
      return result;
    });
  }

  async importCoursesOnce(setKey: string, courses: Course[]): Promise<number> {
    return this.transaction<number>(async (): Promise<number> => {
      const imported = await this.readRows<string>('SELECT set_key FROM imported_course_sets WHERE set_key = ?',
        (row: relationalStore.ResultSet): string => row.getString(0), [setKey]);
      if (imported.length > 0) {
        return -1;
      }
      let added = 0;
      let changed = false;
      for (const course of courses) {
        if (course.name.trim() === '' || !Number.isInteger(course.start) ||
          !Number.isInteger(course.end) || course.end <= course.start) {
          throw new Error('课表中存在无效课程。');
        }
        const existing = await this.findMatchingCourseIds(course);
        if (existing.length === 0) {
          await this.store.executeSql(INSERT_COURSE, [course.name, course.location, course.start, course.end,
            course.teacher ?? '', course.colorIndex ?? 0]);
          added++;
          changed = true;
        } else if (course.teacher !== undefined && course.teacher !== '') {
          // Previously hand-entered rows may have a custom location or colour. Fill only the empty teacher.
          await this.store.executeSql("UPDATE courses SET teacher = ? WHERE id = ? AND teacher = ''",
            [course.teacher, existing[0]]);
          changed = true;
        }
      }
      await this.store.executeSql('INSERT INTO imported_course_sets (set_key) VALUES (?)', [setKey]);
      if (changed) {
        await this.store.executeSql(BUMP_REVISION);
      }
      return added;
    });
  }

  private async findMatchingCourseIds(course: Course): Promise<number[]> {
    return this.readRows<number>('SELECT id FROM courses WHERE name = ? AND start_minute = ? AND end_minute = ?',
      (row: relationalStore.ResultSet): number => row.getLong(0), [course.name, course.start, course.end]);
  }

  async saveTask(task: Task): Promise<void> {
    if (task.colorIndex !== undefined && (!Number.isInteger(task.colorIndex) || task.colorIndex < 0 || task.colorIndex > 7)) {
      throw new Error('请选择有效的卡片颜色。');
    }
    if (task.remainingMinutes !== undefined && (!Number.isInteger(task.remainingMinutes) || task.remainingMinutes < 0 ||
      task.remainingMinutes > 1440)) {
      throw new Error('剩余耗时必须是 1～1440 的整数。');
    }
    if (task.id === 0) {
      if (task.remainingMinutes === 0) {
        throw new Error('新任务的剩余耗时至少为 1 分钟。');
      }
      await this.writeInput(`INSERT INTO tasks (name, deadline, duration, priority, category, remaining_minutes,
        color_index, allow_split) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`, [task.name, task.deadline, task.durationMinutes,
        task.priority, task.category ?? TaskCategory.Unclassified, task.remainingMinutes ?? task.durationMinutes,
        task.colorIndex ?? 0, task.allowSplit ? 1 : 0]);
      return;
    }
    await this.transaction(async (): Promise<void> => {
      const completed = await this.guardTask(task.id);
      if (!completed && task.remainingMinutes === 0) {
        throw new Error('待完成任务的剩余耗时至少为 1 分钟。');
      }
      const allowSplit = task.allowSplit === undefined ? null : Number(task.allowSplit);
      await this.store.executeSql(`UPDATE tasks SET name = ?, deadline = ?, duration = ?, priority = ?,
        category = COALESCE(?, category), color_index = COALESCE(?, color_index), allow_split = COALESCE(?, allow_split),
        remaining_minutes = CASE WHEN completed_at IS NOT NULL THEN 0
          ELSE COALESCE(?, CASE WHEN remaining_minutes = duration
            AND NOT EXISTS (SELECT 1 FROM focus_sessions WHERE focus_sessions.task_id = tasks.id)
            THEN ? ELSE remaining_minutes END, ?) END
        WHERE id = ? AND archived = 0`, [task.name, task.deadline, task.durationMinutes, task.priority,
        task.category ?? null, task.colorIndex ?? null, allowSplit, task.remainingMinutes ?? null, task.durationMinutes,
        task.durationMinutes, task.id]);
      await this.store.executeSql(BUMP_REVISION);
    });
  }

  async saveAvailability(availability: Availability): Promise<void> {
    const values: relationalStore.ValueType[] = [availability.start, availability.end];
    if (availability.id === 0) {
      await this.writeInput('INSERT INTO availability (start_minute, end_minute) VALUES (?, ?)', values);
    } else {
      values.push(availability.id);
      await this.writeInput('UPDATE availability SET start_minute = ?, end_minute = ? WHERE id = ?', values);
    }
  }

  async copyPreviousWeekAvailability(weekStart: number): Promise<AvailabilityCopyResult> {
    return this.transaction<AvailabilityCopyResult>(async (): Promise<AvailabilityCopyResult> => {
      const previousWeek = weekStart - WEEK_MINUTES;
      const ranges = await this.readRows<TimeRange>(`SELECT start_minute, end_minute FROM availability
        WHERE start_minute < ? AND end_minute > ? ORDER BY start_minute, id`,
        (row: relationalStore.ResultSet): TimeRange => ({ start: row.getLong(0), end: row.getLong(1) }),
        [weekStart + WEEK_MINUTES, previousWeek]);
      const existing = new Set<string>(ranges.map((range: TimeRange): string => `${range.start}/${range.end}`));
      const result: AvailabilityCopyResult = { added: 0, skipped: 0 };
      for (const range of ranges) {
        if (range.start >= weekStart) {
          break;
        }
        const start = Math.max(range.start, previousWeek) + WEEK_MINUTES;
        const end = Math.min(range.end, weekStart) + WEEK_MINUTES;
        const key = `${start}/${end}`;
        if (existing.has(key)) {
          result.skipped++;
          continue;
        }
        await this.store.executeSql('INSERT INTO availability (start_minute, end_minute) VALUES (?, ?)', [start, end]);
        existing.add(key);
        result.added++;
      }
      if (result.added > 0) {
        await this.store.executeSql(BUMP_REVISION);
      }
      return result;
    });
  }

  async deleteRecord(kind: RecordKind, id: number): Promise<void> {
    if (kind === RecordKind.Course) {
      await this.writeInput('DELETE FROM courses WHERE id = ?', [id]);
    } else if (kind === RecordKind.Task) {
      await this.transaction(async (): Promise<void> => {
        await this.guardTask(id);
        await this.store.executeSql('UPDATE tasks SET archived = 1 WHERE id = ?', [id]);
        await this.store.executeSql(BUMP_REVISION);
      });
    } else {
      await this.writeInput('DELETE FROM availability WHERE id = ?', [id]);
    }
  }

  async saveWeeklyGoal(minutes: number): Promise<void> {
    if (!Number.isInteger(minutes) || minutes < 30 || minutes > 10080) {
      throw new Error('每周学习目标必须是 30～10080 的整数分钟。');
    }
    await this.transaction(async (): Promise<void> => {
      await this.store.executeSql('UPDATE planner_state SET weekly_goal_minutes = ? WHERE id = 1', [minutes]);
    });
  }

  async savePlan(plan: PlanResult, expectedRevision: number, expectedPlanGeneration?: number,
    reviewsWholePlan: boolean = true, newTasks: Task[] = []): Promise<boolean> {
    return this.transaction<boolean>(async (): Promise<boolean> => {
      const state = await this.readState();
      if (state.inputRevision !== expectedRevision ||
        (expectedPlanGeneration !== undefined && state.planGeneration !== expectedPlanGeneration)) {
        return false;
      }

      const idMap = new Map<number, number>();
      for (const task of newTasks) {
        if (task.name.trim() === '' || !Number.isInteger(task.durationMinutes) ||
          task.durationMinutes < 1 || task.durationMinutes > 1440) {
          throw new Error('新任务信息无效，无法保存。');
        }
        const remaining = task.remainingMinutes ?? task.durationMinutes;
        if (!Number.isInteger(remaining) || remaining < 1 || remaining > 1440) {
          throw new Error('新任务的剩余耗时至少为 1 分钟。');
        }
        const colorIndex = task.colorIndex ?? 0;
        if (!Number.isInteger(colorIndex) || colorIndex < 0 || colorIndex > 7) {
          throw new Error('请选择有效的卡片颜色。');
        }
        await this.store.executeSql(`INSERT INTO tasks (name, deadline, duration, priority, category, remaining_minutes,
          color_index, allow_split) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`, [task.name.trim(), task.deadline, task.durationMinutes,
          task.priority, task.category ?? TaskCategory.Unclassified, remaining, colorIndex, task.allowSplit ? 1 : 0]);
        const inserted = await this.readRows<number>('SELECT MAX(id) FROM tasks',
          (row: relationalStore.ResultSet): number => row.getLong(0));
        if (inserted.length === 0 || inserted[0] <= 0) {
          throw new Error('未能读取新任务编号。');
        }
        idMap.set(task.id, inserted[0]);
      }

      await this.store.executeSql('DELETE FROM plan_items');
      let rowOrder = 0;
      const insert = `INSERT INTO plan_items
        (task_id, name, duration, row_order, start_minute, end_minute, reason, locked) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`;
      for (const task of plan.scheduled) {
        const taskId = idMap.get(task.taskId) ?? task.taskId;
        if (taskId <= 0) {
          throw new Error('排程中存在未保存的新任务。');
        }
        await this.store.executeSql(insert, [taskId, task.name, task.durationMinutes,
          rowOrder++, task.start, task.end, '', task.locked ? 1 : 0]);
      }
      for (const task of plan.unscheduled) {
        const taskId = idMap.get(task.taskId) ?? task.taskId;
        if (taskId <= 0) {
          throw new Error('排程中存在未保存的新任务。');
        }
        await this.store.executeSql(insert, [taskId, task.name, task.durationMinutes,
          rowOrder++, null, null, task.reason, 0]);
      }
      const nextRevision = newTasks.length > 0 ? expectedRevision + 1 : expectedRevision;
      await this.store.executeSql(`UPDATE planner_state SET input_revision = ?, plan_week = ?, plan_revision = ?,
        plan_generation = plan_generation + 1 WHERE id = 1`,
        [nextRevision, plan.weekStart,
          !reviewsWholePlan && state.weekStart === plan.weekStart && newTasks.length === 0 ? state.planRevision : nextRevision]);
      return true;
    });
  }

  async setPlanItemLocked(weekStart: number, taskId: number, start: number, end: number, locked: boolean,
    expectedRevision: number): Promise<boolean> {
    return this.transaction<boolean>(async (): Promise<boolean> => {
      const state = await this.readState();
      if (state.weekStart !== weekStart || state.inputRevision !== expectedRevision) {
        return false;
      }
      const segment = "task_id = ? AND start_minute = ? AND end_minute = ? AND reason = ''";
      const rows = await this.readRows<number>('SELECT locked FROM plan_items WHERE ' + segment,
        (row: relationalStore.ResultSet): number => row.getLong(0), [taskId, start, end]);
      if (rows.length === 0) {
        return false;
      }
      const value = locked ? 1 : 0;
      if (rows[0] !== value) {
        await this.store.executeSql('UPDATE plan_items SET locked = ? WHERE ' + segment, [value, taskId, start, end]);
        await this.store.executeSql(`UPDATE planner_state SET input_revision = input_revision + 1,
          plan_revision = CASE WHEN plan_revision = input_revision THEN input_revision + 1 ELSE plan_revision END
          WHERE id = 1`);
      }
      return true;
    });
  }

  async completeTask(taskId: number, nowMs: number): Promise<void> {
    await this.transaction(async (): Promise<void> => {
      if (await this.guardTask(taskId)) {
        return;
      }
      await this.store.executeSql('UPDATE tasks SET completed_at = ?, remaining_minutes = 0 WHERE id = ?',
        [nowMs, taskId]);
      await this.store.executeSql(BUMP_REVISION);
    });
  }

  async startFocus(taskId: number, nowMs: number,
    settings: FocusTimerSettings = { pomodoroMode: true, pomodoroMinutes: DEFAULT_POMODORO_MINUTES }): Promise<void> {
    this.validateFocusTimer(settings);
    await this.transaction(async (): Promise<void> => {
      const active = await this.readActive();
      if (active !== null) {
        if (active.taskId === taskId) {
          return;
        }
        throw new PlannerStateError('请先结束当前专注，再切换任务。');
      }
      const remaining = await this.readRows<number>(
        'SELECT COALESCE(remaining_minutes, duration) FROM tasks WHERE id = ? AND archived = 0 AND completed_at IS NULL',
        (row: relationalStore.ResultSet): number => row.getLong(0), [taskId]);
      if (remaining.length === 0) {
        throw new PlannerStateError('请选择一项待完成的任务。');
      }
      await this.store.executeSql(`INSERT INTO focus_sessions (task_id, started_at, initial_remaining, active_slot,
        pomodoro_mode, pomodoro_minutes) VALUES (?, ?, ?, 1, ?, ?)`,
        [taskId, nowMs, remaining[0], settings.pomodoroMode ? 1 : 0, settings.pomodoroMinutes]);
      await this.store.executeSql(`INSERT INTO focus_segments (session_id, start_ms)
        SELECT id, ? FROM focus_sessions WHERE active_slot = 1`, [nowMs]);
    });
  }

  async pauseFocus(sessionId: number, nowMs: number): Promise<void> {
    await this.transaction(async (): Promise<void> => {
      const active = await this.requireActive(sessionId);
      if (!active.paused) {
        await this.closeSegment(sessionId, nowMs);
      }
    });
  }

  async resumeFocus(sessionId: number, nowMs: number): Promise<void> {
    await this.transaction(async (): Promise<void> => {
      const active = await this.requireActive(sessionId);
      if (active.paused) {
        await this.openFocusSegment(sessionId, nowMs);
      }
    });
  }

  async changeFocusTimer(sessionId: number, settings: FocusTimerSettings, nowMs: number): Promise<void> {
    this.validateFocusTimer(settings);
    await this.transaction(async (): Promise<void> => {
      const active = await this.requireActive(sessionId);
      if (!active.paused) {
        throw new PlannerStateError('请先暂停专注，再切换时长或模式。');
      }
      if (active.pomodoroMode === settings.pomodoroMode && active.pomodoroMinutes === settings.pomodoroMinutes) {
        return;
      }
      const elapsed = await this.readFocusElapsed(sessionId, nowMs);
      await this.store.executeSql('UPDATE focus_sessions SET pomodoro_mode = ?, pomodoro_minutes = ?, round_base_ms = ? WHERE id = ?',
        [settings.pomodoroMode ? 1 : 0, settings.pomodoroMinutes, elapsed, sessionId]);
    });
  }

  async startNextPomodoro(sessionId: number, nowMs: number): Promise<void> {
    await this.transaction(async (): Promise<void> => {
      const active = await this.requireActive(sessionId);
      const elapsed = await this.readFocusElapsed(sessionId, nowMs);
      if (!active.pomodoroMode || !pomodoroProgress(elapsed, active.pomodoroMinutes, active.roundBaseMs).completed) {
        throw new PlannerStateError('请先完成当前这一轮番茄钟。');
      }
      await this.store.executeSql('UPDATE focus_sessions SET round_base_ms = ?, round_index = round_index + 1 WHERE id = ?',
        [elapsed, sessionId]);
      if (active.paused) {
        await this.openFocusSegment(sessionId, nowMs);
      }
    });
  }

  private validateFocusTimer(settings: FocusTimerSettings): void {
    if (!Number.isInteger(settings.pomodoroMinutes) || settings.pomodoroMinutes < 1 || settings.pomodoroMinutes > 1440) {
      throw new PlannerStateError('专注时长需为 1～1440 的整数分钟。');
    }
  }

  private async readFocusElapsed(sessionId: number, nowMs: number): Promise<number> {
    const rows = await this.readRows<number>(
      'SELECT COALESCE(SUM(MAX(0, COALESCE(end_ms, ?) - start_ms)), 0) FROM focus_segments WHERE session_id = ?',
      (row: relationalStore.ResultSet): number => row.getLong(0), [nowMs, sessionId]);
    return rows[0];
  }

  private async openFocusSegment(sessionId: number, nowMs: number): Promise<void> {
    await this.store.executeSql(`INSERT INTO focus_segments (session_id, start_ms)
      SELECT ?, MAX(?, COALESCE(MAX(end_ms), ?)) FROM focus_segments WHERE session_id = ?`,
      [sessionId, nowMs, nowMs, sessionId]);
  }

  async finishFocus(sessionId: number, nowMs: number, remainingMinutes?: number): Promise<void> {
    if (remainingMinutes !== undefined &&
      (!Number.isInteger(remainingMinutes) || remainingMinutes < 0 || remainingMinutes > 1440)) {
      throw new Error('剩余耗时必须是 0～1440 的整数。');
    }
    await this.transaction(async (): Promise<void> => {
      const active = await this.readActive();
      if (active === null || active.id !== sessionId) {
        const finished = await this.readRows<number>(
          'SELECT id FROM focus_sessions WHERE id = ? AND finished_at IS NOT NULL',
          (row: relationalStore.ResultSet): number => row.getLong(0), [sessionId]);
        if (finished.length > 0) {
          return;
        }
        throw new PlannerStateError('本次专注记录不存在。');
      }
      await this.closeSegment(sessionId, nowMs);
      await this.store.executeSql('UPDATE focus_sessions SET active_slot = NULL, finished_at = ? WHERE id = ?',
        [nowMs, sessionId]);
      if (remainingMinutes !== undefined) {
        await this.store.executeSql('UPDATE tasks SET remaining_minutes = ?, completed_at = ? WHERE id = ?',
          [remainingMinutes, remainingMinutes === 0 ? nowMs : null, active.taskId]);
        if (remainingMinutes !== active.initialRemaining) {
          await this.store.executeSql(BUMP_REVISION);
        }
      }
    });
  }

  private async closeSegment(sessionId: number, nowMs: number): Promise<void> {
    await this.store.executeSql(`UPDATE focus_segments SET end_ms = MAX(start_ms, ?)
      WHERE session_id = ? AND end_ms IS NULL`, [nowMs, sessionId]);
  }

  private async readActive(): Promise<ActiveFocus | null> {
    const rows = await this.readRows<ActiveFocus>(
      `SELECT f.id, f.task_id, f.started_at, f.initial_remaining,
        NOT EXISTS (SELECT 1 FROM focus_segments s WHERE s.session_id = f.id AND s.end_ms IS NULL),
        f.pomodoro_mode, f.pomodoro_minutes, f.round_base_ms, f.round_index
        FROM focus_sessions f WHERE f.active_slot = 1`,
      (row: relationalStore.ResultSet): ActiveFocus => ({
        id: row.getLong(0), taskId: row.getLong(1), startedAt: row.getLong(2),
        initialRemaining: row.getLong(3), paused: row.getLong(4) !== 0,
        pomodoroMode: row.getLong(5) !== 0, pomodoroMinutes: row.getLong(6),
        roundBaseMs: row.getLong(7), roundIndex: row.getLong(8)
      }));
    return rows.length === 0 ? null : rows[0];
  }

  private async requireActive(sessionId: number): Promise<ActiveFocus> {
    const active = await this.readActive();
    if (active === null || active.id !== sessionId) {
      throw new PlannerStateError('本次专注已结束。');
    }
    return active;
  }

  private async guardTask(taskId: number): Promise<boolean> {
    const active = await this.readActive();
    if (active !== null && active.taskId === taskId) {
      throw new PlannerStateError('请先结束该任务的专注，再修改任务。');
    }
    const rows = await this.readRows<number>('SELECT completed_at IS NOT NULL FROM tasks WHERE id = ? AND archived = 0',
      (row: relationalStore.ResultSet): number => row.getLong(0), [taskId]);
    if (rows.length === 0) {
      throw new PlannerStateError('任务已删除。');
    }
    return rows[0] !== 0;
  }

  private async writeInput(sql: string, values: relationalStore.ValueType[]): Promise<void> {
    await this.transaction(async (): Promise<void> => {
      await this.store.executeSql(sql, values);
      await this.store.executeSql(BUMP_REVISION);
    });
  }

  private static enqueue<T>(work: () => Promise<T>): Promise<T> {
    const result = PlannerRepository.pending.then(work);
    PlannerRepository.pending = result.then((): void => {}, (): void => {});
    return result;
  }

  private async transaction<T>(work: () => Promise<T>): Promise<T> {
    return PlannerRepository.enqueue<T>(async (): Promise<T> => {
      this.store.beginTransaction();
      try {
        const result = await work();
        this.store.commit();
        return result;
      } catch (error) {
        this.store.rollBack();
        throw error as Error;
      }
    });
  }

  private async readState(): Promise<PlanState> {
    const rows = await this.readRows<PlanState>(
      'SELECT input_revision, plan_revision, plan_week, plan_generation, weekly_goal_minutes FROM planner_state WHERE id = 1',
      (row: relationalStore.ResultSet): PlanState => ({
        inputRevision: row.getLong(0), planRevision: row.isColumnNull(1) ? -1 : row.getLong(1),
        weekStart: row.isColumnNull(2) ? null : row.getLong(2), planGeneration: row.getLong(3),
        weeklyGoalMinutes: row.getLong(4)
      })
    );
    if (rows.length !== 1) {
      throw new Error('Missing planner state');
    }
    return rows[0];
  }

  private async readPlan(weekStart: number): Promise<PlanResult> {
    const scheduled = await this.readRows<ScheduledTask>(
      `SELECT task_id, name, duration, start_minute, end_minute, locked FROM plan_items
        WHERE reason = '' ORDER BY row_order`,
      (row: relationalStore.ResultSet): ScheduledTask => {
        const task: ScheduledTask = {
          taskId: row.getLong(0), name: row.getString(1), durationMinutes: row.getLong(2),
          start: row.getLong(3), end: row.getLong(4)
        };
        if (row.getLong(5) === 1) {
          task.locked = true;
        }
        return task;
      }
    );
    const unscheduled = await this.readRows<UnscheduledTask>(
      "SELECT task_id, name, duration, reason FROM plan_items WHERE reason <> '' ORDER BY row_order",
      (row: relationalStore.ResultSet): UnscheduledTask => ({
        taskId: row.getLong(0), name: row.getString(1), durationMinutes: row.getLong(2),
        reason: row.getString(3) as UnscheduledReason
      })
    );
    return { weekStart: weekStart, scheduled: scheduled, unscheduled: unscheduled };
  }

  private async readRows<T>(sql: string, read: (row: relationalStore.ResultSet) => T,
    values: relationalStore.ValueType[] = []): Promise<T[]> {
    const cursor = await this.store.querySql(sql, values);
    const rows: T[] = [];
    try {
      while (cursor.goToNextRow()) {
        rows.push(read(cursor));
      }
    } finally {
      cursor.close();
    }
    return rows;
  }
}
