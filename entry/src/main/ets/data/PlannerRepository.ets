import type { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { RecordKind, UnscheduledReason } from '../model/PlannerModels';
import type { Availability, Course, PlanResult, PlannerSnapshot, Priority, ScheduledTask, Task,
  UnscheduledTask } from '../model/PlannerModels';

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
    plan_week INTEGER, plan_revision INTEGER
  )`,
  `CREATE TABLE IF NOT EXISTS plan_items (
    task_id INTEGER PRIMARY KEY, name TEXT NOT NULL, duration INTEGER NOT NULL, row_order INTEGER NOT NULL,
    start_minute INTEGER, end_minute INTEGER, reason TEXT NOT NULL,
    CHECK ((reason = '' AND start_minute IS NOT NULL AND end_minute IS NOT NULL AND end_minute > start_minute)
        OR (reason IN ('overdue', 'no_continuous_slot') AND start_minute IS NULL AND end_minute IS NULL))
  )`,
  'INSERT OR IGNORE INTO planner_state (id, input_revision) VALUES (1, 0)'
];

interface PlanState {
  inputRevision: number;
  planRevision: number;
  weekStart: number | null;
}

export class PlannerRepository {
  private store: relationalStore.RdbStore;

  private constructor(store: relationalStore.RdbStore) {
    this.store = store;
  }

  static async open(context: common.UIAbilityContext): Promise<PlannerRepository> {
    const store = await relationalStore.getRdbStore(context, {
      name: 'study_planner.db',
      securityLevel: relationalStore.SecurityLevel.S1
    });
    for (const sql of SCHEMA) {
      await store.executeSql(sql);
    }
    return new PlannerRepository(store);
  }

  async load(): Promise<PlannerSnapshot> {
    const courses = await this.readRows<Course>(
      'SELECT id, name, location, start_minute, end_minute FROM courses ORDER BY start_minute, id',
      (row: relationalStore.ResultSet): Course => ({
        id: row.getLong(0), name: row.getString(1), location: row.getString(2),
        start: row.getLong(3), end: row.getLong(4)
      })
    );
    const tasks = await this.readRows<Task>(
      'SELECT id, name, deadline, duration, priority FROM tasks ORDER BY deadline, priority DESC, id',
      (row: relationalStore.ResultSet): Task => ({
        id: row.getLong(0), name: row.getString(1), deadline: row.getLong(2),
        durationMinutes: row.getLong(3), priority: row.getLong(4) as Priority
      })
    );
    const availability = await this.readRows<Availability>(
      'SELECT id, start_minute, end_minute FROM availability ORDER BY start_minute, id',
      (row: relationalStore.ResultSet): Availability => ({ id: row.getLong(0), start: row.getLong(1), end: row.getLong(2) })
    );
    const state = await this.readState();
    const plan = state.weekStart === null ? null : await this.readPlan(state.weekStart);
    return {
      courses: courses, tasks: tasks, availability: availability,
      inputRevision: state.inputRevision, planRevision: state.planRevision, plan: plan
    };
  }

  async saveCourse(course: Course): Promise<void> {
    const values: relationalStore.ValueType[] = [course.name, course.location, course.start, course.end];
    if (course.id === 0) {
      await this.writeInput('INSERT INTO courses (name, location, start_minute, end_minute) VALUES (?, ?, ?, ?)', values);
    } else {
      values.push(course.id);
      await this.writeInput('UPDATE courses SET name = ?, location = ?, start_minute = ?, end_minute = ? WHERE id = ?', values);
    }
  }

  async saveTask(task: Task): Promise<void> {
    const values: relationalStore.ValueType[] = [task.name, task.deadline, task.durationMinutes, task.priority];
    if (task.id === 0) {
      await this.writeInput('INSERT INTO tasks (name, deadline, duration, priority) VALUES (?, ?, ?, ?)', values);
    } else {
      values.push(task.id);
      await this.writeInput('UPDATE tasks SET name = ?, deadline = ?, duration = ?, priority = ? WHERE id = ?', values);
    }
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

  async deleteRecord(kind: RecordKind, id: number): Promise<void> {
    if (kind === RecordKind.Course) {
      await this.writeInput('DELETE FROM courses WHERE id = ?', [id]);
    } else if (kind === RecordKind.Task) {
      await this.writeInput('DELETE FROM tasks WHERE id = ?', [id]);
    } else {
      await this.writeInput('DELETE FROM availability WHERE id = ?', [id]);
    }
  }

  async savePlan(plan: PlanResult, expectedRevision: number): Promise<boolean> {
    this.store.beginTransaction();
    try {
      const state = await this.readState();
      if (state.inputRevision !== expectedRevision) {
        this.store.commit();
        return false;
      }

      await this.store.executeSql('DELETE FROM plan_items');
      let rowOrder = 0;
      const insert = `INSERT INTO plan_items
        (task_id, name, duration, row_order, start_minute, end_minute, reason) VALUES (?, ?, ?, ?, ?, ?, ?)`;
      for (const task of plan.scheduled) {
        await this.store.executeSql(insert, [task.taskId, task.name, task.durationMinutes,
          rowOrder++, task.start, task.end, '']);
      }
      for (const task of plan.unscheduled) {
        await this.store.executeSql(insert, [task.taskId, task.name, task.durationMinutes,
          rowOrder++, null, null, task.reason]);
      }
      await this.store.executeSql('UPDATE planner_state SET plan_week = ?, plan_revision = ? WHERE id = 1',
        [plan.weekStart, expectedRevision]);
      this.store.commit();
      return true;
    } catch (error) {
      this.store.rollBack();
      throw error as Error;
    }
  }

  private async writeInput(sql: string, values: relationalStore.ValueType[]): Promise<void> {
    this.store.beginTransaction();
    try {
      await this.store.executeSql(sql, values);
      await this.store.executeSql('UPDATE planner_state SET input_revision = input_revision + 1 WHERE id = 1');
      this.store.commit();
    } catch (error) {
      this.store.rollBack();
      throw error as Error;
    }
  }

  private async readState(): Promise<PlanState> {
    const rows = await this.readRows<PlanState>(
      'SELECT input_revision, plan_revision, plan_week FROM planner_state WHERE id = 1',
      (row: relationalStore.ResultSet): PlanState => ({
        inputRevision: row.getLong(0), planRevision: row.isColumnNull(1) ? -1 : row.getLong(1),
        weekStart: row.isColumnNull(2) ? null : row.getLong(2)
      })
    );
    if (rows.length !== 1) {
      throw new Error('Missing planner state');
    }
    return rows[0];
  }

  private async readPlan(weekStart: number): Promise<PlanResult> {
    const scheduled = await this.readRows<ScheduledTask>(
      "SELECT task_id, name, duration, start_minute, end_minute FROM plan_items WHERE reason = '' ORDER BY row_order",
      (row: relationalStore.ResultSet): ScheduledTask => ({
        taskId: row.getLong(0), name: row.getString(1), durationMinutes: row.getLong(2),
        start: row.getLong(3), end: row.getLong(4)
      })
    );
    const unscheduled = await this.readRows<UnscheduledTask>(
      "SELECT task_id, name, duration, reason FROM plan_items WHERE reason <> '' ORDER BY row_order",
      (row: relationalStore.ResultSet): UnscheduledTask => ({
        taskId: row.getLong(0), name: row.getString(1), durationMinutes: row.getLong(2),
        reason: row.getString(3) === UnscheduledReason.Overdue ?
          UnscheduledReason.Overdue : UnscheduledReason.NoContinuousSlot
      })
    );
    return { weekStart: weekStart, scheduled: scheduled, unscheduled: unscheduled };
  }

  private async readRows<T>(sql: string, read: (row: relationalStore.ResultSet) => T): Promise<T[]> {
    const cursor = await this.store.querySql(sql);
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
