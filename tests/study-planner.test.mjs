import { deepStrictEqual, equal, rejects } from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';
import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';

// Run the actual ArkTS business modules on Node. ArkData is adapted to host
// SQLite so the same schema, writes, queries and transaction boundaries run.
const storeKey = Symbol.for('study-planner-test-store');
const arkDataUrl = 'data:text/javascript,' + encodeURIComponent(`
  export const relationalStore = {
    SecurityLevel: { S1: 1 },
    getRdbStore: async () => globalThis[Symbol.for('study-planner-test-store')]
  };
`);
registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier === '@kit.ArkData') {
      return { url: arkDataUrl, shortCircuit: true };
    }
    if (context.parentURL?.endsWith('.ets') && specifier.startsWith('.')) {
      return { url: new URL(`${specifier}.ets`, context.parentURL).href, shortCircuit: true };
    }
    return nextResolve(specifier, context);
  },
  load(url, context, nextLoad) {
    if (url.endsWith('.ets')) {
      const source = readFileSync(new URL(url), 'utf8');
      return { format: 'module', source: stripTypeScriptTypes(source, { mode: 'transform', sourceUrl: url }),
        shortCircuit: true };
    }
    return nextLoad(url, context);
  }
});

const { generatePlan } = await import('../entry/src/main/ets/logic/Scheduler.ets');
const { parseBeijing, formatDate, formatTime, startOfBeijingWeek, MINUTE_MS } =
  await import('../entry/src/main/ets/logic/BeijingTime.ets');
const { parseDuration, validateRange } = await import('../entry/src/main/ets/logic/Validation.ets');
const { Priority, RecordKind, UnscheduledReason } = await import('../entry/src/main/ets/model/PlannerModels.ets');
const { PlannerRepository } = await import('../entry/src/main/ets/data/PlannerRepository.ets');

const monday = '2026-11-09';
const minute = (time, date = monday) => parseBeijing(date, time);
const week = minute('00:00');
const now = minute('18:00') * MINUTE_MS;
const course = { id: 1, name: '软件工程', location: '301 教室', start: minute('19:30'), end: minute('20:00') };
const free = { id: 1, start: minute('19:00'), end: minute('21:00') };
const task = (id, name, time, durationMinutes, priority = Priority.Normal) =>
  ({ id, name, deadline: minute(time), durationMinutes, priority });
const tasks = [task(1, '高数作业', '20:30', 60), task(2, '英语复习', '20:45', 30),
  task(3, '程序设计作业', '21:00', 60)];

test('计划样例避开课程，保留未安排任务，并允许恰好在截止时结束', () => {
  const availability = [free];
  const original = structuredClone(availability);
  const result = generatePlan([course], tasks, availability, week, now);
  deepStrictEqual(result.scheduled.map(({ name, start, end }) => [name, formatTime(start), formatTime(end)]), [
    ['英语复习', '19:00', '19:30'], ['程序设计作业', '20:00', '21:00']
  ]);
  deepStrictEqual(result.unscheduled.map(({ taskId, reason }) => [taskId, reason]), [
    [1, UnscheduledReason.NoContinuousSlot]
  ]);
  deepStrictEqual(availability, original);
});

test('同一截止时间按优先级和录入顺序分配唯一时段', () => {
  const result = generatePlan([], [task(3, '高后录', '20:00', 60, Priority.High),
    task(1, '中先录', '20:00', 60), task(2, '高先录', '20:00', 60, Priority.High)], [free], week, now);
  deepStrictEqual(result.scheduled.map((item) => item.taskId), [2]);
  deepStrictEqual(result.unscheduled.map((item) => item.taskId), [3, 1]);
});

test('合并相邻和重叠的空闲时间，同时排除当前分钟已过去的部分', () => {
  const availability = [
    { id: 1, start: minute('19:00'), end: minute('19:30') },
    { id: 2, start: minute('19:30'), end: minute('20:00') },
    { id: 3, start: minute('19:45'), end: minute('20:30') }
  ];
  const result = generatePlan([], [task(1, '已过期', '19:00', 10), task(2, '复习', '20:30', 89)],
    availability, week, minute('19:00') * MINUTE_MS + 1);
  equal(result.unscheduled[0].reason, UnscheduledReason.Overdue);
  deepStrictEqual(result.scheduled.map(({ start, end }) => [formatTime(start), formatTime(end)]),
    [['19:01', '20:30']]);
});

test('没有空闲时段或时段全在目标周之外时报告未安排', () => {
  for (const availability of [[], [{ id: 1, start: minute('19:00', '2026-11-16'),
    end: minute('21:00', '2026-11-16') }]]) {
    const result = generatePlan([], [tasks[0]], availability, week, now);
    equal(result.scheduled.length, 0);
    equal(result.unscheduled[0].reason, UnscheduledReason.NoContinuousSlot);
  }
});

test('北京时间周边界与设备时区无关，日期、时段与耗时校验拒绝无效输入', () => {
  const beijingMonday = Date.parse('2026-11-08T16:00:00Z') / MINUTE_MS;
  equal(formatDate(beijingMonday), monday);
  equal(startOfBeijingWeek(beijingMonday), week);
  equal(startOfBeijingWeek(beijingMonday - 1), week - 7 * 1440);
  equal(Number.isNaN(parseBeijing('2026-02-29', '10:00')), true);
  equal(Number.isNaN(parseBeijing(monday, '24:00')), true);
  equal(validateRange(monday, '20:00', '19:00').range, null);
  deepStrictEqual(validateRange(monday, '19:00', '20:00').range, { start: minute('19:00'), end: minute('20:00') });
  for (const invalid of ['0', '1441', '1.5', '1e2', '']) {
    equal(Number.isNaN(parseDuration(invalid)), true);
  }
  equal(parseDuration('1440'), 1440);
});

class SqliteAdapter {
  constructor() {
    this.db = new DatabaseSync(':memory:');
  }

  async executeSql(sql, args = []) {
    this.db.prepare(sql).run(...args);
  }

  async querySql(sql) {
    const query = this.db.prepare(sql);
    query.setReturnArrays(true);
    const rows = query.all();
    let index = -1;
    return {
      goToNextRow: () => ++index < rows.length,
      getLong: (column) => rows[index][column],
      getString: (column) => rows[index][column],
      isColumnNull: (column) => rows[index][column] === null,
      close: () => {}
    };
  }

  beginTransaction() { this.db.exec('BEGIN'); }
  commit() { this.db.exec('COMMIT'); }
  rollBack() { this.db.exec('ROLLBACK'); }
}

test('录入、预览、保存、重复确认和改课后拒绝旧预览', async () => {
  const adapter = new SqliteAdapter();
  globalThis[storeKey] = adapter;
  try {
    const repo = await PlannerRepository.open({});
    await repo.saveCourse({ ...course, id: 0 });
    await repo.saveAvailability({ ...free, id: 0 });
    for (const item of tasks) {
      await repo.saveTask({ ...item, id: 0 });
    }
    const inputs = await repo.load();
    equal(inputs.inputRevision, 5);
    const preview = generatePlan(inputs.courses, inputs.tasks, inputs.availability, week, now);
    equal((await repo.load()).plan, null);
    equal(await repo.savePlan(preview, inputs.inputRevision), true);
    equal(await repo.savePlan(preview, inputs.inputRevision), true);

    const reopened = await PlannerRepository.open({});
    deepStrictEqual((await reopened.load()).plan, preview);

    await reopened.saveCourse({ ...inputs.courses[0], end: minute('20:15') });
    const changed = await reopened.load();
    equal(changed.planRevision, inputs.inputRevision);
    equal(changed.inputRevision, inputs.inputRevision + 1);
    equal(await reopened.savePlan(preview, inputs.inputRevision), false);
    deepStrictEqual((await reopened.load()).plan, preview);
    const refreshed = generatePlan(changed.courses, changed.tasks, changed.availability, week, now);
    equal(await reopened.savePlan(refreshed, changed.inputRevision), true);
    deepStrictEqual((await reopened.load()).plan, refreshed);

    await reopened.deleteRecord(RecordKind.Availability, inputs.availability[0].id);
    equal((await reopened.load()).availability.length, 0);
  } finally {
    adapter.db.close();
    delete globalThis[storeKey];
  }
});

test('事务替换计划中途失败后保留上一份结果和版本', async () => {
  const adapter = new SqliteAdapter();
  globalThis[storeKey] = adapter;
  try {
    const repo = await PlannerRepository.open({});
    await repo.saveTask({ ...tasks[1], id: 0 });
    const inputs = await repo.load();
    const valid = generatePlan([], inputs.tasks, [free], week, now);
    equal(await repo.savePlan(valid, inputs.inputRevision), true);
    const duplicate = { ...valid, scheduled: [valid.scheduled[0], valid.scheduled[0]] };
    await rejects(repo.savePlan(duplicate, inputs.inputRevision), /UNIQUE/);
    const recovered = await repo.load();
    deepStrictEqual(recovered.plan, valid);
    equal(recovered.planRevision, inputs.inputRevision);
  } finally {
    adapter.db.close();
    delete globalThis[storeKey];
  }
});
