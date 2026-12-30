import { deepStrictEqual, equal, rejects, throws } from 'node:assert/strict';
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
  export const preferences = {
    getPreferences: async () => globalThis[Symbol.for('study-planner-test-calendar')].preferences
  };
`);
const calendarKey = Symbol.for('study-planner-test-calendar');
const abilityKitUrl = 'data:text/javascript,' + encodeURIComponent(`
  export const abilityAccessCtrl = {
    GrantStatus: { PERMISSION_GRANTED: 0 },
    createAtManager: () => globalThis[Symbol.for('study-planner-test-calendar')].permissions
  };
`);
const calendarKitUrl = 'data:text/javascript,' + encodeURIComponent(`
  export const calendarManager = {
    CalendarType: { LOCAL: 'local' }, EventType: { NORMAL: 0 },
    EventFilter: { filterById: (ids) => ids },
    getCalendarManager: () => globalThis[Symbol.for('study-planner-test-calendar')].manager
  };
`);
const networkUrl = 'data:text/javascript,' + encodeURIComponent(`
  export const http = {
    RequestMethod: { POST: 'POST' }, HttpDataType: { STRING: 'string' },
    createHttp: () => globalThis[Symbol.for('study-planner-test-http')]()
  };
`);
const assetUrl = 'data:text/javascript,' + encodeURIComponent(`
  const store = () => globalThis[Symbol.for('study-planner-test-asset')];
  export const asset = {
    Tag: { ALIAS: 1, SECRET: 2, RETURN_TYPE: 3, ACCESSIBILITY: 4, SYNC_TYPE: 5, CONFLICT_RESOLUTION: 6 },
    ReturnType: { ALL: 0, ATTRIBUTES: 1 }, Accessibility: { DEVICE_UNLOCKED: 2 }, SyncType: { NEVER: 0 },
    ConflictResolution: { OVERWRITE: 0 }, ErrorCode: { NOT_FOUND: 24000002 },
    async add(data) {
      if (store().fail) throw new Error('unavailable');
      store().saved = structuredClone(data);
    },
    async query(selector) {
      const saved = store().saved;
      if (!saved || String(saved.get(1)) !== String(selector.get(1))) throw { code: asset.ErrorCode.NOT_FOUND };
      const result = structuredClone(saved);
      if (selector.get(3) === asset.ReturnType.ATTRIBUTES) result.delete(2);
      return [result];
    },
    async remove(selector) {
      if (!store().saved || String(store().saved.get(1)) !== String(selector.get(1))) throw { code: 24000002 };
      store().saved = null;
    }
  };
  export const util = {
    TextEncoder: class { encodeInto(s) { return new TextEncoder().encode(s); } },
    TextDecoder: { create: () => ({decodeToString: b => new TextDecoder().decode(b)}) }
  };
`);
registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier === '@kit.AssetStoreKit' || specifier === '@kit.ArkTS') {
      return { url: assetUrl, shortCircuit: true };
    }
    if (specifier === '@kit.NetworkKit') {
      return { url: networkUrl, shortCircuit: true };
    }
    if (specifier === '@kit.ArkData') {
      return { url: arkDataUrl, shortCircuit: true };
    }
    if (specifier === '@kit.AbilityKit') {
      return { url: abilityKitUrl, shortCircuit: true };
    }
    if (specifier === '@kit.CalendarKit') {
      return { url: calendarKitUrl, shortCircuit: true };
    }
    if (context.parentURL && new URL(context.parentURL).pathname.endsWith('.ets') && specifier.startsWith('.')) {
      return { url: new URL(`${specifier}.ets`, context.parentURL).href, shortCircuit: true };
    }
    return nextResolve(specifier, context);
  },
  load(url, context, nextLoad) {
    if (new URL(url).pathname.endsWith('.ets')) {
      const source = readFileSync(new URL(url), 'utf8');
      return { format: 'module', source: stripTypeScriptTypes(source, { mode: 'transform', sourceUrl: url }),
        shortCircuit: true };
    }
    return nextLoad(url, context);
  }
});

const { generatePlan } = await import('../entry/src/main/ets/logic/Scheduler.ets');
const { freeStudySlots, placeTaskInFreeSlot, tasksForFreeSlot, weekStudyWindows } =
  await import('../entry/src/main/ets/logic/FreeTime.ets');
const { todaySummary, weeklyReview, dailyFocusTrend, weeklyReviewForWeek, weeklyAnalytics, studyStreakDays,
  focusElapsedMs, pomodoroProgress, suggestedRemaining } =
  await import('../entry/src/main/ets/logic/Workbench.ets');
const { parseBeijing, formatDate, formatTime, startOfBeijingWeek, MINUTE_MS } =
  await import('../entry/src/main/ets/logic/BeijingTime.ets');
const { parseDuration, validateRange, validateTaskSchedule } = await import('../entry/src/main/ets/logic/Validation.ets');
const { PlanLockReason, Priority, RecordKind, TaskCategory, UnscheduledReason } =
  await import('../entry/src/main/ets/model/PlannerModels.ets');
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

test('可分段任务使用多个截止前空档并扣除课程，优先选择连续时段', () => {
  const wednesday = '2026-11-11';
  const split = { ...task(1, '期末复习', '21:00', 120), deadline: minute('21:00', wednesday),
    allowSplit: true, remainingMinutes: 90 };
  const mondayAvailability = { ...free, end: minute('20:00') };
  const wednesdayAvailability = { id: 2, start: minute('20:00', wednesday), end: minute('22:00', wednesday) };
  const availability = [mondayAvailability, wednesdayAvailability];
  const result = generatePlan([course], [split], availability, week, now);
  deepStrictEqual(result.scheduled.map(({ start, end }) => [start, end]), [
    [minute('19:00'), minute('19:30')], [minute('20:00', wednesday), minute('21:00', wednesday)]
  ]);
  deepStrictEqual(result.unscheduled, []);
  const legacy = generatePlan([course], [{ ...split, allowSplit: false }], availability, week, now);
  equal(legacy.scheduled.length, 0);
  equal(legacy.unscheduled[0].reason, UnscheduledReason.NoContinuousSlot);
  const contiguous = generatePlan([course], [split], [mondayAvailability,
    { ...wednesdayAvailability, start: minute('19:30', wednesday) }], week, now);
  deepStrictEqual(contiguous.scheduled.map(({ start, end }) => [start, end]),
    [[minute('19:30', wednesday), minute('21:00', wednesday)]]);
});

test('分段总时间不足时释放试排时段，后续任务仍能占用', () => {
  const availability = [{ id: 1, start: minute('19:00'), end: minute('19:30') },
    { id: 2, start: minute('20:00'), end: minute('20:30') }];
  const split = { ...task(1, '时间不足', '20:30', 75), allowSplit: true };
  const result = generatePlan([], [split, task(2, '短任务', '21:00', 30)], availability, week, now);
  deepStrictEqual(result.unscheduled.map(({ taskId, reason }) => [taskId, reason]), [[1, UnscheduledReason.InsufficientTime]]);
  deepStrictEqual(result.scheduled.map(({ taskId, start, end }) => [taskId, start, end]),
    [[2, minute('19:00'), minute('19:30')]]);
});

test('重排优先保留有效锁定，冲突时报告锁定失效并使用新时段', () => {
  const locked = { taskId: 2, name: '保留时段', start: minute('20:00'), end: minute('20:30'), durationMinutes: 30, locked: true };
  const previous = { weekStart: week, scheduled: [locked], unscheduled: [] };
  const items = [task(1, '先截止', '19:45', 45), task(2, locked.name, '21:00', 30)];
  const preserved = generatePlan([], items, [free], week, now, previous);
  deepStrictEqual(preserved.scheduled.find(({ taskId }) => taskId === 2), locked);

  const clash = { ...course, start: minute('20:00'), end: minute('20:10') };
  const moved = generatePlan([clash], items, [free], week, now, previous);
  deepStrictEqual(moved.lockWarnings, [{ ...locked, reason: PlanLockReason.CourseConflict }]);
  deepStrictEqual(moved.scheduled.map(({ taskId, start, end, locked: isLocked }) => [taskId, start, end, isLocked]),
    [[1, minute('19:00'), minute('19:45'), undefined], [2, minute('20:10'), minute('20:40'), undefined]]);
});

test('保留合法的分段锁定，并将剩余的不足时长列入未安排', () => {
  const locked = { taskId: 1, name: '已锁定部分', start: minute('19:00'), end: minute('19:30'), durationMinutes: 30, locked: true };
  const previous = { weekStart: week, scheduled: [locked], unscheduled: [] };
  const availability = [{ id: 1, start: locked.start, end: locked.end }];
  const split = { ...task(1, locked.name, '21:00', 90), allowSplit: true };
  const result = generatePlan([], [split], availability, week, now, previous);
  deepStrictEqual(result.scheduled, [locked]);
  deepStrictEqual(result.unscheduled, [{ taskId: 1, name: locked.name, durationMinutes: 60,
    reason: UnscheduledReason.InsufficientTime }]);
  const contiguous = generatePlan([], [{ ...split, allowSplit: false }], availability, week, now, previous);
  deepStrictEqual(contiguous.scheduled, []);
  deepStrictEqual(contiguous.lockWarnings, [{ ...locked, reason: PlanLockReason.RemainingChanged }]);
});

test('同周重排比较按任务汇总时段变化，区分新增、时段调整和移除', async () => {
  const { comparePlanTimes } = await import('../entry/src/main/ets/logic/PlanChanges.ets');
  const segment = (taskId, start, end) => ({ taskId, name: `任务${taskId}`, start: minute(start), end: minute(end),
    durationMinutes: minute(end) - minute(start) });
  const previous = { weekStart: week,
    scheduled: [segment(1, '19:00', '19:30'), segment(2, '19:30', '20:00'), segment(4, '20:00', '20:15')], unscheduled: [] };
  const next = { weekStart: week, scheduled: [segment(1, '19:00', '19:30'), segment(3, '19:30', '20:00'),
    segment(4, '20:00', '20:15'), segment(1, '20:15', '20:45')], unscheduled: [] };
  const original = structuredClone(previous);
  const result = comparePlanTimes(previous, next);
  deepStrictEqual(result.slice().sort((a, b) => a.taskId - b.taskId), [
    { taskId: 1, name: '任务1', before: [{ start: minute('19:00'), end: minute('19:30') }], after: [
      { start: minute('19:00'), end: minute('19:30') }, { start: minute('20:15'), end: minute('20:45') }] },
    { taskId: 2, name: '任务2', before: [{ start: minute('19:30'), end: minute('20:00') }], after: [] },
    { taskId: 3, name: '任务3', before: [], after: [{ start: minute('19:30'), end: minute('20:00') }] }
  ]);
  deepStrictEqual(previous, original);
  deepStrictEqual(comparePlanTimes(null, next), []);
  deepStrictEqual(comparePlanTimes({ ...previous, weekStart: week - 7 * 1440 }, next), []);
});

test('确认前时段已经开始或者未安排任务到期时要求重新排程', async () => {
  const { hasExpiredPlanPreview } = await import('../entry/src/main/ets/logic/PlanChanges.ets');
  const pending = [task(1, '复习', '21:00', 30)];
  const plan = generatePlan([], pending, [free], week, now);
  const startsAt = plan.scheduled[0].start * MINUTE_MS;
  equal(hasExpiredPlanPreview(plan, pending, startsAt - 1), false);
  equal(hasExpiredPlanPreview(plan, pending, startsAt), false);
  equal(hasExpiredPlanPreview(plan, pending, startsAt + 1), true);
  const deadline = pending[0].deadline * MINUTE_MS;
  const unscheduled = generatePlan([], pending, [], week, now);
  equal(hasExpiredPlanPreview(unscheduled, pending, deadline - 1), false);
  equal(hasExpiredPlanPreview(unscheduled, pending, deadline), true);
  const alreadyOverdue = generatePlan([], pending, [], week, deadline);
  equal(hasExpiredPlanPreview(alreadyOverdue, pending, deadline + 1), false);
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

  async querySql(sql, args = []) {
    const query = this.db.prepare(sql);
    query.setReturnArrays(true);
    const rows = query.all(...args);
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

test('新库首次启动兼容只能读到已提交表结构的 ArkData 连接，重开后保留数据', async () => {
  const store = new SqliteAdapter();
  const reader = new SqliteAdapter();
  globalThis[storeKey] = store;
  try {
    const query = store.querySql.bind(store);
    store.querySql = (sql, args) => /^PRAGMA table_info/i.test(sql)
      ? reader.querySql(sql, args) : query(sql, args);
    const repo = await PlannerRepository.open({});
    store.querySql = query;
    await repo.saveTask({ ...tasks[0], id: 0 });
    const reopened = await PlannerRepository.open({});
    const snapshot = await reopened.load();
    equal(snapshot.tasks[0].name, tasks[0].name);
    equal(snapshot.planGeneration, 0);
    equal(snapshot.weeklyGoalMinutes, 300);
  } finally {
    reader.db.close();
    store.db.close();
    delete globalThis[storeKey];
  }
});

test('每天有 13 个整点小时，跳过已开始或与课程和任务重叠的小时', () => {
  const snapshot = blankSnapshot();
  const beforeDay = minute('07:00') * MINUTE_MS;
  const all = freeStudySlots(snapshot, week, week, beforeDay);
  equal(all.length, 13);
  deepStrictEqual(all[0], { start: minute('08:00'), end: minute('09:00') });
  deepStrictEqual(all[12], { start: minute('20:00'), end: minute('21:00') });
  snapshot.tasks = tasks;
  snapshot.courses = [course, { ...course, id: 2, start: minute('16:50'), end: minute('17:00') }];
  snapshot.plan = { weekStart: week, scheduled: [
    { taskId: 2, name: tasks[1].name, start: minute('18:30'), end: minute('19:00'), durationMinutes: 30 }
  ], unscheduled: [] };
  deepStrictEqual(freeStudySlots(snapshot, week, week, minute('16:30') * MINUTE_MS), [
    { start: minute('17:00'), end: minute('18:00') },
    { start: minute('20:00'), end: minute('21:00') }
  ]);
  deepStrictEqual(freeStudySlots(snapshot, week, week, minute('20:00') * MINUTE_MS + 1), []);
  equal(freeStudySlots(snapshot, week, week, minute('21:05') * MINUTE_MS, true)[0].start, minute('08:00'));
  equal(weekStudyWindows(week).length, 7);
  equal(weekStudyWindows(week)[6].end, minute('21:00', '2026-11-15'));
});

test('手动安排从所选小时整点开始，排除超时、冲突和已开始的选项', () => {
  const snapshot = blankSnapshot();
  snapshot.tasks = tasks.concat([task(4, '较长作业', '22:00', 90), task(5, '短作业', '21:00', 20)]);
  snapshot.courses = [course];
  snapshot.plan = { weekStart: week, scheduled: [
    { taskId: 2, name: tasks[1].name, start: minute('18:30'), end: minute('19:00'), durationMinutes: 30 }
  ], unscheduled: [] };
  const slot = { start: minute('20:00'), end: minute('21:00') };
  deepStrictEqual(tasksForFreeSlot(snapshot, week, slot, now).map((item) => item.task.id), [3, 5]);
  const manual = placeTaskInFreeSlot(snapshot, week, slot, 3, now);
  equal(manual.scheduled[0].taskId, 2);
  deepStrictEqual(manual.scheduled[1], { taskId: 3, name: tasks[2].name,
    start: minute('20:00'), end: minute('21:00'), durationMinutes: 60, locked: true });
  const replanned = generatePlan(snapshot.courses, snapshot.tasks, weekStudyWindows(week), week, now, manual);
  deepStrictEqual(replanned.scheduled.find((row) => row.taskId === 3), manual.scheduled[1]);

  const short = placeTaskInFreeSlot(snapshot, week, slot, 5, now);
  deepStrictEqual(short.scheduled[1], { taskId: 5, name: '短作业',
    start: minute('20:00'), end: minute('20:20'), durationMinutes: 20, locked: true });
  deepStrictEqual(tasksForFreeSlot({ ...snapshot, plan: short }, week, slot, now), []);
  throws(() => placeTaskInFreeSlot(snapshot, week, slot, 1, now), /截止前/);
  throws(() => placeTaskInFreeSlot(snapshot, week, slot, 4, now), /超过 60 分钟/);
  throws(() => placeTaskInFreeSlot(snapshot, week, { start: minute('19:00'), end: minute('20:00') }, 3, now), /占用/);
  throws(() => placeTaskInFreeSlot(snapshot, week, { start: minute('19:15'), end: minute('20:15') }, 3, now), /整点/);
  throws(() => placeTaskInFreeSlot(snapshot, week, { start: minute('21:00'), end: minute('22:00') }, 3, now), /整点/);
  throws(() => placeTaskInFreeSlot(snapshot, week, slot, 3, minute('20:00') * MINUTE_MS + 1), /已开始/);
});

test('保存手动安排可以重开读取，且不会抹掉旧周计划的待调整状态', async () => {
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    await repo.saveTask({ ...tasks[2], id: 0 });
    const initial = await repo.load();
    equal(await repo.savePlan({ weekStart: week, scheduled: [], unscheduled: [] },
      initial.inputRevision, initial.planGeneration), true);
    await repo.saveCourse({ ...course, id: 0 });
    const snapshot = await repo.load();
    const slot = { start: minute('20:00'), end: minute('21:00') };
    const manual = placeTaskInFreeSlot(snapshot, week, slot, snapshot.tasks[0].id, now);
    equal(await repo.savePlan(manual, snapshot.inputRevision, snapshot.planGeneration, false), true);
    equal(await repo.savePlan(manual, snapshot.inputRevision, snapshot.planGeneration, false), false);
    const reloaded = await (await PlannerRepository.open({})).load();
    deepStrictEqual(reloaded.plan, manual);
    equal(reloaded.planRevision, snapshot.planRevision);
    equal(reloaded.planRevision < reloaded.inputRevision, true);
  });
});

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

function blankSnapshot() {
  return { courses: [], tasks: [], availability: [], archivedTasks: [], focusSegments: [], activeFocus: null,
    plan: null, planRevision: -1, planGeneration: 0, inputRevision: 0 };
}

async function withStore(run) {
  const store = new SqliteAdapter();
  globalThis[storeKey] = store;
  try {
    await run(store);
  } finally {
    store.db.close();
    delete globalThis[storeKey];
  }
}

test('已保存的同一任务多段排程、剩余时长与锁定在重新打开后保留', async () => {
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    await repo.saveTask({ ...task(0, '复习', '21:00', 90), allowSplit: true });
    const initial = await repo.load();
    const item = initial.tasks[0];
    equal(item.allowSplit, true);
    const id = item.id;
    const first = { taskId: id, name: item.name, durationMinutes: 30, start: minute('19:00'), end: minute('19:30') };
    const second = { ...first, start: minute('20:00'), end: minute('20:30') };
    const plan = { weekStart: week, scheduled: [first, second], unscheduled: [{ taskId: id, name: item.name,
      durationMinutes: 30, reason: UnscheduledReason.InsufficientTime }] };
    equal(await repo.savePlan(plan, initial.inputRevision), true);
    const committed = await repo.load();
    const updateLock = (desired, revision) => repo.setPlanItemLocked(week, id, second.start, second.end, desired, revision);
    equal(await updateLock(true, committed.inputRevision), true);
    const reopened = await PlannerRepository.open({});
    const saved = await reopened.load();
    deepStrictEqual(saved.plan, { ...plan, scheduled: [first, { ...second, locked: true }] });
    equal(saved.inputRevision, committed.inputRevision + 1);
    equal(saved.planRevision, saved.inputRevision);
    equal(await repo.savePlan(plan, committed.inputRevision), false);
    equal(await updateLock(true, saved.inputRevision), true);
    equal((await repo.load()).inputRevision, saved.inputRevision);
    equal(await repo.setPlanItemLocked(week, id, second.start, second.end + 1, false, saved.inputRevision), false);

    const { allowSplit, ...legacyUpdate } = item;
    await repo.saveTask({ ...legacyUpdate, name: '改名' });
    const stale = await reopened.load();
    equal(stale.tasks[0].allowSplit, true);
    equal(await updateLock(false, stale.inputRevision), true);
    const unlocked = await reopened.load();
    deepStrictEqual(unlocked.plan, plan);
    equal(unlocked.planRevision, saved.planRevision);
    await repo.saveTask({ ...legacyUpdate, allowSplit: false });
    equal((await reopened.load()).tasks[0].allowSplit ?? false, false);
  });
});

test('课程占用锁定时段后，重排保留原计划直到确认写入', async () => {
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    const laterDate = '2026-11-11';
    await repo.saveTask({ ...task(0, '复习', '21:00', 90), deadline: minute('21:00', laterDate), allowSplit: true });
    await repo.saveAvailability({ id: 0, start: minute('19:00'), end: minute('19:30') });
    await repo.saveAvailability({ id: 0, start: minute('20:00', laterDate), end: minute('21:00', laterDate) });
    const initial = await repo.load();
    const plan = generatePlan(initial.courses, initial.tasks, initial.availability, week, now);
    equal(plan.scheduled.length, 2);
    equal(await repo.savePlan(plan, initial.inputRevision), true);
    const lockedSlot = plan.scheduled[0];
    equal(await repo.setPlanItemLocked(week, lockedSlot.taskId, lockedSlot.start, lockedSlot.end, true,
      initial.inputRevision), true);

    await repo.saveCourse({ ...course, id: 0, start: lockedSlot.start, end: lockedSlot.end });
    const changed = await repo.load();
    const preview = generatePlan(changed.courses, changed.tasks, changed.availability, week, now, changed.plan);
    equal(preview.lockWarnings[0].reason, PlanLockReason.CourseConflict);
    deepStrictEqual(preview.scheduled, []);
    equal(preview.unscheduled[0].durationMinutes, 90);
    deepStrictEqual((await repo.load()).plan, changed.plan);
    equal(changed.plan.scheduled[0].locked, true);

    equal(await repo.savePlan(preview, changed.inputRevision), true);
    const reopened = await PlannerRepository.open({});
    const applied = await reopened.load();
    deepStrictEqual(applied.plan, { weekStart: week, scheduled: [], unscheduled: preview.unscheduled });
    equal(applied.planRevision, applied.inputRevision);
  });
});

test('同一输入版本的旧预览不能覆盖另一份已确认的计划', async () => {
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    const baseline = await repo.load();
    const early = { weekStart: week, scheduled: [], unscheduled: [] };
    const later = { ...early, weekStart: week + 7 * 1440 };
    equal(await repo.savePlan(later, baseline.inputRevision, baseline.planGeneration), true);
    equal(await repo.savePlan(early, baseline.inputRevision, baseline.planGeneration), false);
    const snapshot = await repo.load();
    equal(snapshot.inputRevision, baseline.inputRevision);
    equal(snapshot.planGeneration, baseline.planGeneration + 1);
    deepStrictEqual(snapshot.plan, later);
  });
});

test('排程设置拒绝无效截止日期、时刻和预计耗时', () => {
  const invalidDate = validateTaskSchedule('2026-02-29', '17:00', '90');
  equal(Number.isNaN(invalidDate.deadline), true);
  equal(invalidDate.dateError !== '', true);
  equal(invalidDate.timeError, '');

  for (const [time, duration] of [['24:00', '0'], ['17:60', '1441'], ['17:0', '1.5']]) {
    const invalid = validateTaskSchedule(monday, time, duration);
    equal(Number.isNaN(invalid.deadline), true);
    equal(Number.isNaN(invalid.durationMinutes), true);
    equal(invalid.timeError !== '', true);
    equal(invalid.durationError !== '', true);
  }
  const valid = validateTaskSchedule(monday, ' 17:00 ', ' 90 ');
  equal(valid.deadline, Date.parse('2026-11-09T09:00:00Z') / MINUTE_MS);
  equal(valid.durationMinutes, 90);
});

test('自定义截止时间、预计耗时和优先级重新打开后参与排程', async () => {
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    const settings = validateTaskSchedule(monday, '17:00', '90');
    await repo.saveAvailability({ id: 0, start: minute('15:00'), end: minute('18:00') });
    await repo.saveTask({ id: 0, name: '普通任务', deadline: settings.deadline,
      durationMinutes: settings.durationMinutes, priority: Priority.Normal });
    await repo.saveTask({ id: 0, name: '高优先级任务', deadline: settings.deadline,
      durationMinutes: settings.durationMinutes, priority: Priority.High });

    const reopened = await PlannerRepository.open({});
    const snapshot = await reopened.load();
    const plan = generatePlan(snapshot.courses, snapshot.tasks, snapshot.availability, week, minute('14:00') * MINUTE_MS);
    deepStrictEqual(plan.scheduled.map(({ name, start, end }) => [name, formatTime(start), formatTime(end)]),
      [['高优先级任务', '15:00', '16:30']]);
    deepStrictEqual(plan.unscheduled.map(({ name, reason }) => [name, reason]),
      [['普通任务', UnscheduledReason.NoContinuousSlot]]);
  });
});

test('更改任务预计耗时会更新未开始任务的排程用时，并保留已记录的专注进度', async () => {
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    await repo.saveTask({ ...tasks[0], id: 0 });
    const saved = (await repo.load()).tasks[0];
    const changeEstimate = (durationMinutes) => repo.saveTask({ id: saved.id, name: saved.name,
      deadline: saved.deadline, durationMinutes, priority: saved.priority });

    await changeEstimate(90);
    equal((await repo.load()).tasks[0].remainingMinutes, 90);
    await repo.startFocus(saved.id, now);
    const focus = (await repo.load()).activeFocus;
    await repo.finishFocus(focus.id, now + 20 * MINUTE_MS, 90);
    await changeEstimate(120);

    const updated = (await repo.load()).tasks[0];
    equal(updated.durationMinutes, 120);
    equal(updated.remainingMinutes, 90);
    equal(updated.completedAt, null);

    const completedAt = now + 40 * MINUTE_MS;
    await repo.completeTask(saved.id, completedAt);
    await changeEstimate(150);
    const completed = (await repo.load()).tasks[0];
    equal(completed.durationMinutes, 150);
    equal(completed.remainingMinutes, 0);
    equal(completed.completedAt, completedAt);
  });
});

test('标记过期任务完成后重新打开，过期任务归入已完成且其他任务仍待完成', async () => {
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    await repo.saveTask({ ...tasks[0], id: 0, name: '过期作业' });
    await repo.saveTask({ ...tasks[1], id: 0, name: '另一项作业' });
    const original = (await repo.load()).tasks.find((item) => item.name === '过期作业');
    const completedAt = original.deadline * MINUTE_MS + 60 * MINUTE_MS;
    await repo.completeTask(original.id, completedAt);
    await repo.completeTask(original.id, completedAt + MINUTE_MS);
    const reopened = await PlannerRepository.open({});
    const snapshot = await reopened.load();
    const completed = snapshot.tasks.filter((item) => item.completedAt != null);
    deepStrictEqual(completed.map((item) => [item.id, item.completedAt, item.remainingMinutes]),
      [[original.id, completedAt, 0]]);
    deepStrictEqual(snapshot.tasks.filter((item) => item.completedAt == null).map((item) => item.name),
      ['另一项作业']);
  });
});

test('任务到期提醒只接受支持的提前量并拒绝已到的提醒时刻', async () => {
  const { isTaskReminderLead, taskReminderIsFuture } = await import('../entry/src/main/ets/logic/TaskReminder.ets');
  const deadline = minute('17:00', '2026-11-10');
  const oneHourBefore = Date.parse('2026-11-10T08:00:00Z');
  const oneDayBefore = Date.parse('2026-11-09T09:00:00Z');
  for (const [lead, triggerMs] of [[60, oneHourBefore], [1440, oneDayBefore]]) {
    equal(isTaskReminderLead(lead), true);
    equal(taskReminderIsFuture(deadline, lead, triggerMs - 1), true);
    equal(taskReminderIsFuture(deadline, lead, triggerMs), false);
    equal(taskReminderIsFuture(deadline, lead, triggerMs + 1), false);
  }
  for (const lead of [0, -60, 30, 60.5, Infinity]) {
    equal(isTaskReminderLead(lead), false);
    equal(taskReminderIsFuture(deadline, lead, oneDayBefore - 1), false);
  }
  equal(taskReminderIsFuture(NaN, 60, oneHourBefore), false);
  equal(taskReminderIsFuture(deadline, 60, NaN), false);
});

test('系统日历提醒在授权后持久化，改期时更新同一事件，完成与重开后清理', async () => {
  const { TaskReminders } = await import('../entry/src/main/ets/data/TaskReminders.ets');
  const readPermission = 'ohos.permission.READ_CALENDAR';
  const writePermission = 'ohos.permission.WRITE_CALENDAR';
  const granted = new Set();
  let grantOnRequest = false;
  let prompts = 0;
  let nextEventId = 1;
  const events = new Map();
  const trackedReminders = new Map();
  const personal = { getAccount: () => ({ name: '个人日历', type: 'local' }),
    getEvents: () => { throw new Error('不能读取个人日历'); } };
  const calendars = [personal];
  const previousCanIUse = globalThis.canIUse;
  globalThis.canIUse = () => true;
  globalThis[calendarKey] = {
    preferences: {
      async has(key) { return trackedReminders.has(key); },
      async put(key, value) { trackedReminders.set(key, value); },
      async delete(key) { trackedReminders.delete(key); },
      async flush() {}
    },
    permissions: {
      checkAccessTokenSync: (_token, permission) => granted.has(permission) ? 0 : -1,
      async requestPermissionsFromUser(_context, permissions) {
        prompts++;
        if (grantOnRequest) {
          permissions.forEach((permission) => granted.add(permission));
        }
      }
    },
    manager: {
      async getAllCalendars() { return calendars; },
      async createCalendar(account) {
        const calendar = {
          getAccount: () => account,
          async getEvents(ids, keys) {
            if (keys === undefined) {
              return [...events.values()].map(({ identifier, ...event }) => event);
            }
            return [...events.values()].filter((event) => ids.includes(event.id))
              .map((event) => Object.fromEntries(keys.map((key) => [key, event[key]])));
          },
          async addEvent(event) {
            const id = nextEventId++;
            events.set(id, { ...event, id });
            return id;
          },
          async updateEvent(event) {
            equal(events.has(event.id), true);
            events.set(event.id, event);
          },
          async deleteEvent(id) { events.delete(id); }
        };
        calendars.push(calendar);
        return calendar;
      }
    }
  };
  try {
    const context = { applicationInfo: { accessTokenId: 1 } };
    const reminders = new TaskReminders(context);
    const deadline = Math.floor(Date.now() / MINUTE_MS) + 7 * 1440;
    const item = { ...tasks[0], id: 701, deadline };
    equal(await reminders.load(item.id), 0);
    equal(prompts, 0);
    await rejects(reminders.save(item, 60), /允许.*日历/);
    equal(events.size, 0);
    grantOnRequest = true;
    await Promise.all([reminders.save(item, 60), reminders.save(item, 60)]);
    equal(prompts, 2);
    equal(calendars.length, 2);
    equal(events.size, 1);
    const [eventId] = events.keys();
    equal(events.get(eventId).startTime, deadline * MINUTE_MS);
    deepStrictEqual(events.get(eventId).reminderTime, [60]);

    const { TaskReminders: ColdStartReminders } = await import('../entry/src/main/ets/data/TaskReminders.ets?cold-start');
    const coldStart = new ColdStartReminders(context);
    granted.delete(readPermission);
    await rejects(coldStart.load(item.id), /允许.*日历/);
    await rejects(coldStart.remove(item.id), /允许.*日历/);
    equal(events.size, 1);
    granted.add(readPermission);

    const reopened = new TaskReminders(context);
    equal(await reopened.load(item.id), 60);
    await reopened.save(item, 1440);
    const edited = { ...item, name: '改名后任务', deadline: deadline + 180 };
    equal(await reopened.sync(edited), false);
    equal(events.size, 1);
    equal(events.get(eventId).title, '任务截止：改名后任务');
    equal(events.get(eventId).startTime, edited.deadline * MINUTE_MS);
    deepStrictEqual(events.get(eventId).reminderTime, [1440]);

    const restoredId = nextEventId++;
    events.set(restoredId, { ...events.get(eventId), id: restoredId, identifier: 'com.studyplanner.mobile.task-deadline.702' });
    granted.delete(writePermission);
    equal(granted.has(readPermission), true);
    await rejects(reopened.remove(702), /允许.*日历/);
    equal(events.size, 2);
    equal(prompts, 2);
    granted.add(writePermission);
    await reopened.reconcile([{ ...edited, completedAt: Date.now() }]);
    equal(events.size, 0);
    granted.delete(readPermission);
    equal(await coldStart.load(item.id), 0);
  } finally {
    delete globalThis[calendarKey];
    if (previousCanIUse === undefined) {
      delete globalThis.canIUse;
    } else {
      globalThis.canIUse = previousCanIUse;
    }
  }
});

test('沿用上一周的可学习时间保留已有记录，重复操作不影响排程版本', async () => {
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    const previousMonday = '2026-11-02';
    const previousWednesday = '2026-11-04';
    const wednesday = '2026-11-11';
    await repo.saveAvailability({ id: 0, start: minute('19:00', previousMonday), end: minute('21:00', previousMonday) });
    await repo.saveAvailability({ id: 0, start: minute('19:00', previousWednesday), end: minute('20:00', previousWednesday) });
    await repo.saveAvailability({ id: 0, start: minute('19:00', wednesday), end: minute('20:00', wednesday) });
    await repo.saveAvailability({ id: 0, start: minute('20:00', wednesday), end: minute('21:00', wednesday) });
    await repo.saveCourse({ ...course, id: 0 });
    await repo.saveTask({ ...tasks[2], id: 0 });
    const before = await repo.load();
    const preview = generatePlan(before.courses, before.tasks, before.availability, week, now);
    equal(await repo.savePlan(preview, before.inputRevision), true);

    deepStrictEqual(await Promise.all([
      repo.copyPreviousWeekAvailability(week), repo.copyPreviousWeekAvailability(week)
    ]), [{ added: 1, skipped: 1 }, { added: 0, skipped: 2 }]);

    const reopened = await PlannerRepository.open({});
    const after = await reopened.load();
    const copied = after.availability.find((item) => item.start === minute('19:00'));
    equal(copied?.end, minute('21:00'));
    deepStrictEqual(after.availability.filter((item) => item.id !== copied.id), before.availability);
    equal(after.inputRevision, before.inputRevision + 1);
    equal(after.planRevision, before.inputRevision);
    deepStrictEqual(after.plan, preview);
    equal(await reopened.savePlan(preview, before.inputRevision), false);

    const refreshed = generatePlan(after.courses, after.tasks, after.availability, week, now);
    deepStrictEqual(refreshed.scheduled.map(({ start, end }) => [start, end]), [[minute('20:00'), minute('21:00')]]);
  });
});

test('批量沿用可学习时间中途失败会回滚，后续可以重试', async () => {
  await withStore(async (store) => {
    const repo = await PlannerRepository.open({});
    equal((await repo.copyPreviousWeekAvailability(week)).added, 0);
    equal((await repo.load()).inputRevision, 0);
    await repo.saveAvailability({ id: 0, start: minute('19:00', '2026-11-02'), end: minute('20:00', '2026-11-02') });
    await repo.saveAvailability({ id: 0, start: minute('19:00', '2026-11-03'), end: minute('20:00', '2026-11-03') });
    const before = await repo.load();
    store.db.exec(`CREATE TRIGGER fail_copy BEFORE INSERT ON availability
      WHEN NEW.start_minute = ${minute('19:00', '2026-11-10')}
      BEGIN SELECT RAISE(ABORT, 'copy failed'); END`);

    await rejects(repo.copyPreviousWeekAvailability(week), /copy failed/);
    const after = await repo.load();
    deepStrictEqual(after.availability, before.availability);
    equal(after.inputRevision, before.inputRevision);

    store.db.exec('DROP TRIGGER fail_copy');
    deepStrictEqual(await repo.copyPreviousWeekAvailability(week), { added: 2, skipped: 0 });
  });
});

test('旧库首次升级及再次打开保留任务、课程和已确认安排', async () => {
  await withStore(async (store) => {
    // Seed rows before calling open so the new schema cannot silently replace the old data.
    store.db.exec(`
      CREATE TABLE tasks (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
        deadline INTEGER NOT NULL, duration INTEGER NOT NULL, priority INTEGER NOT NULL);
      CREATE TABLE courses (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
        location TEXT NOT NULL, start_minute INTEGER NOT NULL, end_minute INTEGER NOT NULL);
      CREATE TABLE availability (id INTEGER PRIMARY KEY AUTOINCREMENT, start_minute INTEGER NOT NULL,
        end_minute INTEGER NOT NULL);
      CREATE TABLE planner_state (id INTEGER PRIMARY KEY, input_revision INTEGER NOT NULL,
        plan_week INTEGER, plan_revision INTEGER);
      CREATE TABLE plan_items (task_id INTEGER PRIMARY KEY, name TEXT NOT NULL, duration INTEGER NOT NULL,
        row_order INTEGER NOT NULL, start_minute INTEGER, end_minute INTEGER, reason TEXT NOT NULL);`);
    await store.executeSql('INSERT INTO tasks VALUES (7, ?, ?, 60, 2)', ['高数作业', tasks[0].deadline]);
    await store.executeSql('INSERT INTO courses VALUES (3, ?, ?, ?, ?)', [course.name, course.location, course.start, course.end]);
    await store.executeSql('INSERT INTO availability VALUES (9, ?, ?)', [free.start, free.end]);
    await store.executeSql('INSERT INTO planner_state VALUES (1, 3, ?, 3)', [week]);
    await store.executeSql("INSERT INTO plan_items VALUES (7, ?, 60, 0, ?, ?, '')",
      ['高数作业', minute('20:00'), minute('21:00')]);
    for (let openCount = 0; openCount < 2; openCount++) {
      const repo = await PlannerRepository.open({});
      const snapshot = await repo.load();
      equal(snapshot.tasks[0].id, 7);
      equal(snapshot.tasks[0].category, TaskCategory.Unclassified);
      equal(snapshot.tasks[0].remainingMinutes, 60);
      equal(snapshot.tasks[0].completedAt, null);
      equal(snapshot.tasks[0].colorIndex, 0);
      equal(snapshot.courses[0].name, course.name);
      equal(snapshot.availability[0].start, free.start);
      equal(snapshot.plan.scheduled[0].taskId, 7);
      equal(snapshot.inputRevision, snapshot.planRevision);
      equal(snapshot.activeFocus, null);
      deepStrictEqual(snapshot.focusSegments, []);
    }
  });
});

test('专注暂停与恢复均可重开，确认剩余 50 分钟只记实学 25 分钟', async () => {
  await withStore(async () => {
    let repo = await PlannerRepository.open({});
    await repo.saveTask({ ...tasks[0], id: 0, category: TaskCategory.Assignment });
    await repo.saveTask({ ...tasks[1], id: 0, category: TaskCategory.Review });
    const before = await repo.load();
    const firstId = before.tasks[0].id;
    await repo.startFocus(firstId, now);
    repo = await PlannerRepository.open({});
    let snapshot = await repo.load();
    const sessionId = snapshot.activeFocus.id;
    equal(snapshot.activeFocus.initialRemaining, 60);
    equal(snapshot.activeFocus.paused, false);
    await rejects(repo.startFocus(before.tasks[1].id, now + MINUTE_MS));
    await repo.pauseFocus(sessionId, now + 10 * MINUTE_MS);
    repo = await PlannerRepository.open({});
    snapshot = await repo.load();
    equal(snapshot.activeFocus.paused, true);
    equal(focusElapsedMs(snapshot.focusSegments, sessionId, now + 15 * MINUTE_MS), 10 * MINUTE_MS);
    await repo.resumeFocus(sessionId, now + 15 * MINUTE_MS);
    snapshot = await repo.load();
    const end = now + 30 * MINUTE_MS;
    equal(focusElapsedMs(snapshot.focusSegments, sessionId, end), 25 * MINUTE_MS);
    equal(suggestedRemaining(snapshot.activeFocus.initialRemaining, 25 * MINUTE_MS), 35);
    equal(suggestedRemaining(1, 2 * MINUTE_MS), 0);
    await repo.pauseFocus(sessionId, end);
    await rejects(repo.finishFocus(sessionId, end, -1));
    await repo.finishFocus(sessionId, end, 50);
    await repo.finishFocus(sessionId, end, 50);
    snapshot = await (await PlannerRepository.open({})).load();
    equal(snapshot.activeFocus, null);
    equal(snapshot.inputRevision, before.inputRevision + 1);
    equal(snapshot.tasks[0].durationMinutes, 60);
    equal(snapshot.tasks[0].remainingMinutes, 50);
    equal(snapshot.tasks[0].completedAt, null);
    equal(weeklyReview(snapshot, end).totalMs, 25 * MINUTE_MS);
    const next = generatePlan([], snapshot.tasks, [free], week, end);
    equal(next.scheduled.find((item) => item.taskId === firstId).end -
      next.scheduled.find((item) => item.taskId === firstId).start, 50);
    equal(await repo.savePlan(next, before.inputRevision), false);
    await repo.completeTask(firstId, end);
    snapshot = await repo.load();
    const completed = snapshot.tasks.find((item) => item.id === firstId);
    equal(completed.completedAt, end);
    equal(completed.remainingMinutes, 0);
    equal(weeklyReview(snapshot, end).totalMs, 25 * MINUTE_MS);
    const remaining = generatePlan([], snapshot.tasks, [free], week, end);
    equal(remaining.scheduled.some((item) => item.taskId === firstId), false);
    equal(remaining.unscheduled.some((item) => item.taskId === firstId), false);
    await repo.deleteRecord(RecordKind.Task, firstId);
    snapshot = await repo.load();
    deepStrictEqual(weeklyReview(snapshot, end).completed.map((item) => item.id), [firstId]);
    equal(weeklyReview(snapshot, end).totalMs, 25 * MINUTE_MS);
  });
});

test('今日仅列本周已确认安排、未来 48 小时截止和未安排的未完成任务', () => {
  const snapshot = blankSnapshot();
  const justDue = { ...tasks[0], id: 4, deadline: now / MINUTE_MS };
  const in48h = { ...tasks[0], id: 5, deadline: now / MINUTE_MS + 48 * 60 };
  const over48h = { ...tasks[0], id: 6, deadline: in48h.deadline + 1 };
  snapshot.tasks = [tasks[0], { ...tasks[1], completedAt: now }, tasks[2], justDue, in48h, over48h];
  snapshot.courses = [course, { ...course, id: 2, start: week + 1440, end: week + 1480 }];
  const saved = generatePlan([course], tasks, [free], week, now);
  equal(todaySummary(snapshot, now).hasWeekPlan, false);
  snapshot.plan = { ...saved, weekStart: week - 7 * 1440 };
  equal(todaySummary(snapshot, now).hasWeekPlan, false);
  snapshot.plan = saved;
  snapshot.inputRevision = 4;
  snapshot.planRevision = 3;
  const result = todaySummary(snapshot, now);
  equal(result.hasWeekPlan, true);
  equal(result.stale, true);
  deepStrictEqual(result.courses.map((item) => item.id), [course.id]);
  deepStrictEqual(result.scheduled.map((item) => item.taskId), [3]);
  deepStrictEqual(result.upcoming.map((item) => item.id), [1, 3, 5]);
  deepStrictEqual(result.unscheduled.map((item) => item.id), [4, 1, 5, 6]);
});

test('今日显示同一任务的全部当日时段与尚未安排的剩余时间', () => {
  const item = { ...task(1, '分段复习', '21:00', 90), allowSplit: true };
  const scheduled = [{ taskId: 1, name: item.name, durationMinutes: 30,
    start: minute('19:00'), end: minute('19:30'), locked: true },
  { taskId: 1, name: item.name, durationMinutes: 30, start: minute('20:00'), end: minute('20:30') }];
  const snapshot = blankSnapshot();
  snapshot.tasks = [item];
  snapshot.plan = { weekStart: week, scheduled, unscheduled: [{ taskId: 1, name: item.name,
    durationMinutes: 30, reason: UnscheduledReason.InsufficientTime }] };
  const summary = todaySummary(snapshot, now);
  deepStrictEqual(summary.scheduled, scheduled);
  deepStrictEqual(summary.unscheduled.map(({ id }) => id), [1]);
  equal(summary.unscheduledMinutes.get(item.id), 30);
});

test('清空计时保留正时长且不结算任务，暂停区间和重复清空不计时', async () => {
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    await repo.saveTask({ ...tasks[0], id: 0, remainingMinutes: 52 });
    const before = await repo.load();
    const taskId = before.tasks[0].id;
    await repo.startFocus(taskId, now);
    const first = (await repo.load()).activeFocus;
    await repo.pauseFocus(first.id, now + 400);
    await Promise.all([repo.finishFocus(first.id, now + MINUTE_MS), repo.finishFocus(first.id, now + MINUTE_MS)]);
    const afterPause = await (await PlannerRepository.open({})).load();
    equal(afterPause.activeFocus, null);
    equal(weeklyReview(afterPause, now + MINUTE_MS).totalMs, 400);
    deepStrictEqual(afterPause.tasks, before.tasks);
    equal(afterPause.inputRevision, before.inputRevision);

    const restart = now + 2 * MINUTE_MS;
    await repo.startFocus(taskId, restart, { pomodoroMode: false, pomodoroMinutes: 25 });
    const second = (await repo.load()).activeFocus;
    await repo.finishFocus(second.id, restart + 3000);
    const afterRunning = await repo.load();
    equal(afterRunning.activeFocus, null);
    equal(weeklyReview(afterRunning, restart + 10 * MINUTE_MS).totalMs, 3400);
    deepStrictEqual(afterRunning.tasks, before.tasks);
    equal(afterRunning.inputRevision, before.inputRevision);
  });
});

test('专注结算写入失败可重试，并发确认完成只计一次', async () => {
  await withStore(async (store) => {
    const repo = await PlannerRepository.open({});
    await repo.saveTask({ ...tasks[0], id: 0 });
    const initial = await repo.load();
    const taskId = initial.tasks[0].id;
    await repo.startFocus(taskId, now);
    const sessionId = (await repo.load()).activeFocus.id;
    await store.executeSql(`CREATE TRIGGER fail_settlement BEFORE UPDATE OF completed_at ON tasks
      BEGIN SELECT RAISE(ABORT, 'test write failure'); END`);
    const end = now + MINUTE_MS;
    await rejects(repo.finishFocus(sessionId, end, 0), /test write failure/);
    const rolledBack = await repo.load();
    equal(rolledBack.activeFocus.id, sessionId);
    equal(rolledBack.activeFocus.paused, false);
    equal(rolledBack.tasks[0].completedAt, null);
    equal(rolledBack.inputRevision, initial.inputRevision);
    await store.executeSql('DROP TRIGGER fail_settlement');
    await Promise.all([repo.finishFocus(sessionId, end, 0), repo.finishFocus(sessionId, end, 0)]);
    const saved = await repo.load();
    equal(saved.activeFocus, null);
    equal(saved.tasks[0].completedAt, end);
    equal(saved.tasks[0].remainingMinutes, 0);
    equal(saved.inputRevision, initial.inputRevision + 1);
    equal(weeklyReview(saved, end).totalMs, MINUTE_MS);
  });
});

test('复盘跨周截取实际学习区间，分别按完成日与截止日归类', () => {
  const start = week * MINUTE_MS;
  const cutoff = start + 60 * MINUTE_MS;
  const snapshot = blankSnapshot();
  const atDeadline = { ...tasks[0], id: 1, deadline: week + 30, completedAt: start + 30 * MINUTE_MS };
  const late = { ...atDeadline, id: 2, completedAt: atDeadline.completedAt + 1 };
  const previousWeekDue = { ...late, id: 3, deadline: week - 1, completedAt: cutoff };
  const overdue = { ...tasks[0], id: 4, deadline: week + 60 };
  snapshot.tasks = [atDeadline, previousWeekDue, overdue, { ...overdue, id: 5, deadline: week - 1 },
    { ...overdue, id: 6, deadline: week + 61 }];
  snapshot.archivedTasks = [late, { ...overdue, id: 7 }];
  snapshot.focusSegments = [
    { sessionId: 1, taskId: 2, startMs: start - 20 * MINUTE_MS, endMs: start + 10 * MINUTE_MS },
    { sessionId: 1, taskId: 2, startMs: start + 15 * MINUTE_MS, endMs: start + 30 * MINUTE_MS },
    { sessionId: 2, taskId: 4, startMs: cutoff - MINUTE_MS, endMs: null }
  ];
  const report = weeklyReview(snapshot, cutoff);
  equal(report.totalMs, 26 * MINUTE_MS);
  deepStrictEqual(report.completed.map((item) => item.id), [3, 2, 1]);
  deepStrictEqual(report.lateCompleted.map((item) => item.id), [2]);
  deepStrictEqual(report.overdue.map((item) => item.id), [4]);
  equal(report.segments[2].startMs, start);
  equal(report.segments[0].endMs, cutoff);
});

test('每日专注趋势按北京时间拆分跨日片段并与周累计时长一致', () => {
  const start = week * MINUTE_MS;
  const midnight = start + 1440 * MINUTE_MS;
  const cutoff = midnight + 40 * MINUTE_MS;
  const snapshot = blankSnapshot();
  snapshot.focusSegments = [
    { sessionId: 1, taskId: 1, startMs: start - 5 * MINUTE_MS, endMs: start + 10 * MINUTE_MS },
    { sessionId: 2, taskId: 2, startMs: midnight - 10 * MINUTE_MS, endMs: midnight + 5 * MINUTE_MS },
    { sessionId: 2, taskId: 2, startMs: midnight + 15 * MINUTE_MS, endMs: null },
    { sessionId: 3, taskId: 3, startMs: cutoff + 5 * MINUTE_MS, endMs: null }
  ];
  const review = weeklyReview(snapshot, cutoff);
  const trend = dailyFocusTrend(review, cutoff);
  deepStrictEqual(trend.map(({ dayStart }) => dayStart - week), [0, 1440, 2880, 4320, 5760, 7200, 8640]);
  deepStrictEqual(trend.map(({ totalMs }) => totalMs / MINUTE_MS), [20, 30, 0, 0, 0, 0, 0]);
  deepStrictEqual(trend[0].segments.map(({ startMs, endMs }) => [startMs, endMs]),
    [[midnight - 10 * MINUTE_MS, midnight], [start, start + 10 * MINUTE_MS]]);
  deepStrictEqual(trend[1].segments.map(({ startMs, endMs }) => [startMs, endMs]),
    [[midnight + 15 * MINUTE_MS, cutoff], [midnight, midnight + 5 * MINUTE_MS]]);
  equal(trend.reduce((sum, day) => sum + day.totalMs, 0), review.totalMs);
  deepStrictEqual(dailyFocusTrend(weeklyReview(blankSnapshot(), cutoff), cutoff).map(({ totalMs }) => totalMs),
    [0, 0, 0, 0, 0, 0, 0]);
});

test('课程教师与颜色兼容旧调用，重新打开后保留且旧预览失效', async () => {
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    await repo.saveCourse({ ...course, id: 0 });
    let snapshot = await repo.load();
    equal(snapshot.courses[0].teacher, '');
    equal(snapshot.courses[0].colorIndex, 0);
    const oldRevision = snapshot.inputRevision;
    const id = snapshot.courses[0].id;
    await repo.saveCourse({ ...course, id, teacher: '张老师', colorIndex: 4 });
    const reopened = await PlannerRepository.open({});
    snapshot = await reopened.load();
    equal(snapshot.courses[0].teacher, '张老师');
    equal(snapshot.courses[0].colorIndex, 4);
    equal(snapshot.inputRevision, oldRevision + 1);
    await reopened.saveCourse({ ...course, id, name: '软件工程 II' });
    snapshot = await reopened.load();
    equal(snapshot.courses[0].teacher, '张老师');
    equal(snapshot.courses[0].colorIndex, 4);
    equal(await reopened.savePlan({ weekStart: week, scheduled: [], unscheduled: [] }, oldRevision), false);
    await reopened.deleteRecord(RecordKind.Course, id);
    equal((await reopened.load()).courses.length, 0);
  });
});

test('倒数日按北京时间自然日计算，覆盖当天、已过、跨年与闰日', async () => {
  const { countdownDays } = await import('../entry/src/main/ets/logic/TaskCountdown.ets');
  const at = (date, time = '12:00') => parseBeijing(date, time) * MINUTE_MS;
  equal(countdownDays(minute('23:59', '2026-12-07'), at('2026-11-29')), 8);
  equal(countdownDays(minute('23:59', '2026-11-21'), at('2026-11-29')), -8);
  equal(countdownDays(minute('00:01', '2026-11-29'), at('2026-11-29', '23:59')), 0);
  equal(countdownDays(minute('23:59', '2026-12-07'), at('2026-12-08', '00:00')), -1);
  equal(countdownDays(minute('00:00', '2027-01-01'), at('2026-12-31', '23:59')), 1);
  equal(countdownDays(minute('23:59', '2028-03-01'), at('2028-02-28')), 2);
});

test('任务卡片颜色保存重开保留，旧调用不覆盖颜色且非法颜色不写入', async () => {
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    await repo.saveTask({ ...tasks[0], id: 0, colorIndex: 4, remainingMinutes: 45 });
    let saved = (await repo.load()).tasks[0];
    equal(saved.colorIndex, 4);
    await repo.saveTask({ id: saved.id, name: '新名称', deadline: saved.deadline,
      durationMinutes: saved.durationMinutes, priority: saved.priority });
    const reopened = await PlannerRepository.open({});
    saved = (await reopened.load()).tasks[0];
    equal(saved.colorIndex, 4);
    equal(saved.remainingMinutes, 45);
    equal(saved.name, '新名称');
    const revision = (await reopened.load()).inputRevision;
    await rejects(reopened.saveTask({ ...saved, colorIndex: 8 }), /卡片颜色/);
    await rejects(reopened.saveTask({ ...saved, colorIndex: 1.5 }), /卡片颜色/);
    equal((await reopened.load()).inputRevision, revision);
    equal((await reopened.load()).tasks[0].colorIndex, 4);
  });
});

test('点击课程表按用户作息预填节次，休息时段预填半小时', async () => {
  const { courseSlot } = await import('../entry/src/main/ets/logic/Timetable.ets');
  deepStrictEqual(courseSlot(week, 510), { start: week + 480, end: week + 585 });
  deepStrictEqual(courseSlot(week + 4 * 1440, 630), { start: week + 4 * 1440 + 615, end: week + 4 * 1440 + 720 });
  deepStrictEqual(courseSlot(week, 1235), { start: week + 1235, end: week + 1285 });
  deepStrictEqual(courseSlot(week, 600), { start: week + 600, end: week + 630 });
  deepStrictEqual(courseSlot(week, 1439), { start: week + 1410, end: week + 1440 });
});

test('课程列表同名只显示一组，保留各次时间地点和标识且不改变原数据', async () => {
  const { groupCoursesByName } = await import('../entry/src/main/ets/logic/Timetable.ets');
  const rows = [
    { ...course, id: 3, name: ' 信息论 ', start: week + 1440 + 480, end: week + 1440 + 585, teacher: '乙', location: 'B' },
    { ...course, id: 2, name: '信息论', start: week + 480, end: week + 585, teacher: '甲', location: 'A' },
    { ...course, id: 1, name: '密码学', start: week + 615, end: week + 720 }
  ];
  const original = structuredClone(rows);
  const groups = groupCoursesByName(rows);
  deepStrictEqual(groups.map(g => g.name), ['信息论', '密码学']);
  deepStrictEqual(groups[0].courses.map(c => [c.id, c.start, c.teacher, c.location]), [
    [2, week + 480, '甲', 'A'], [3, week + 1440 + 480, '乙', 'B']
  ]);
  deepStrictEqual(groups.flatMap(g => g.courses.map(c => c.id)).sort(), [1, 2, 3]);
  deepStrictEqual(rows, original);
  deepStrictEqual(groupCoursesByName([]), []);
});

test('真实第15周7次课程合并为4张卡片，课表网格仍保留全部7次占用', async () => {
  const { groupCoursesByName, timetableData } = await import('../entry/src/main/ets/logic/Timetable.ets');
  const { buildSemesterCourses, SEMESTER_WEEK_START } = await import('../entry/src/main/ets/data/SemesterTimetable.ets');
  const selectedWeek = SEMESTER_WEEK_START + 14 * 7 * 1440;
  const all = buildSemesterCourses();
  const rows = all.filter(c => c.start >= selectedWeek && c.start < selectedWeek + 7 * 1440);
  equal(rows.length, 7);
  const groups = groupCoursesByName(rows);
  equal(groups.length, 4);
  deepStrictEqual(groups.map(g => g.courses.length), [2, 2, 2, 1]);
  equal(timetableData(rows, selectedWeek).days.flatMap(d => d.items).length, 7);
  equal(all.length, 161);
});

test('课程表跨周过滤、实际时长与重叠并排布局，修改输入后重新计算', async () => {
  const { timetableData } = await import('../entry/src/main/ets/logic/Timetable.ets');
  const rows = [
    { ...course, id: 1, start: week + 480, end: week + 585 },
    { ...course, id: 2, start: week + 510, end: week + 570 },
    { ...course, id: 3, start: week + 585, end: week + 615 },
    { ...course, id: 4, start: week + 7 * 1440 + 480, end: week + 7 * 1440 + 585 },
    { ...course, id: 5, start: week - 30, end: week + 15 }
  ];
  const before = structuredClone(rows);
  const data = timetableData(rows, week);
  equal(data.days.length, 7);
  equal(data.startHour, 0);
  equal(data.endHour, 22);
  deepStrictEqual(data.days[0].items.map(i => [i.course.id, i.lane, i.laneCount]), [[5, 0, 1], [1, 0, 2], [2, 1, 2], [3, 0, 1]]);
  equal(data.days[0].items[1].end - data.days[0].items[1].start, 105);
  equal(data.days[0].items[0].start, week);
  deepStrictEqual(rows, before);
  const edited = timetableData([{ ...rows[0], start: week + 1440 + 480, end: week + 1440 + 585 }], week);
  equal(edited.days[0].items.length, 0);
  equal(edited.days[1].items[0].course.id, 1);
});

test('真实课表21条周次规则展开为161次，包含实验课、课设及第19周', async () => {
  const { buildSemesterCourses, semesterWeek, SEMESTER_COURSE_RULES, SEMESTER_WEEK_START } =
    await import('../entry/src/main/ets/data/SemesterTimetable.ets');
  const rows = buildSemesterCourses();
  equal(SEMESTER_COURSE_RULES.length, 21);
  equal(rows.length, 161);
  equal(new Set(rows.map(c => c.name + '/' + c.start + '/' + c.end)).size, 161);
  equal(semesterWeek(parseBeijing('2026-11-23', '00:00')), 13);
  equal(semesterWeek(parseBeijing('2027-01-04', '00:00')), 19);
  const find = (name, date) => rows.filter(c => c.name === name && formatDate(c.start) === date)
    .map(c => [formatTime(c.start), formatTime(c.end)]);
  deepStrictEqual(find('计算机网络实验', '2026-10-18'), [['08:00', '12:00']]);
  deepStrictEqual(find('计算机网络实验', '2026-10-25'), [['08:00', '12:00']]);
  deepStrictEqual(find('软件工程原理与应用课程设计', '2026-10-30'),
    [['13:10', '14:00'], ['18:45', '21:25']]);
  deepStrictEqual(find('AI辅助可信编程', '2027-01-05'), [['14:00', '15:45']]);
  deepStrictEqual(find('AI辅助可信编程', '2027-01-06'), [['16:15', '18:00']]);
  deepStrictEqual(find('AI辅助可信编程', '2026-12-22'), []);
  equal(rows.filter(c => c.start >= parseBeijing('2026-11-23', '00:00') &&
    c.start < parseBeijing('2026-11-30', '00:00')).length, 8);
  for (let w = 1; w <= 19; w++) {
    const inWeek = rows.filter(c => c.start >= SEMESTER_WEEK_START + (w - 1) * 10080 &&
      c.start < SEMESTER_WEEK_START + w * 10080);
    for (let i = 1; i < inWeek.length; i++) {
      equal(inWeek[i].start >= inWeek[i - 1].end, true, 'unexpected overlap in week ' + w);
    }
  }
});

test('按教学周重复课程保留星期和时间，并正确处理单双周与周次边界', async () => {
  const { buildRepeatedCourses, CourseRepeat } = await import('../entry/src/main/ets/logic/CourseRepeat.ets');
  const source = { id: 0, name: '测试课', teacher: '王老师', location: 'A101', colorIndex: 5,
    start: minute('08:13', '2026-11-24'), end: minute('09:52', '2026-11-24') };
  deepStrictEqual(buildRepeatedCourses(source, '1', '4', CourseRepeat.Odd).map((item) =>
    [formatDate(item.start), formatTime(item.start), formatTime(item.end), item.teacher, item.location, item.colorIndex]), [
    ['2026-09-01', '08:13', '09:52', '王老师', 'A101', 5],
    ['2026-09-15', '08:13', '09:52', '王老师', 'A101', 5]
  ]);
  deepStrictEqual(buildRepeatedCourses(source, '18', '19', CourseRepeat.Even).map((item) => formatDate(item.start)),
    ['2026-12-29']);
  for (const [begin, end, repeat] of [['0', '1', CourseRepeat.Every], ['1', '20', CourseRepeat.Every],
    ['4', '2', CourseRepeat.Every], ['1', '1', CourseRepeat.Even], ['1.5', '2', CourseRepeat.Every]]) {
    throws(() => buildRepeatedCourses(source, begin, end, repeat), /周/);
  }
});

test('批量保存重复课程保留已有记录，且失败时整批回滚', async () => {
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    const manual = { ...course, id: 0, teacher: '原教师', location: '原教室', colorIndex: 4 };
    const later = { ...course, id: 0, start: minute('19:30', '2026-11-16'), end: minute('20:00', '2026-11-16') };
    await repo.saveCourse(manual);
    const before = await repo.load();
    const batch = [{ ...manual, teacher: '新教师', location: '新教室', colorIndex: 2 }, later];
    deepStrictEqual(await repo.saveRepeatedCourses(batch), { added: 1, skipped: 1 });
    deepStrictEqual(await repo.saveRepeatedCourses(batch), { added: 0, skipped: 2 });

    const reopened = await PlannerRepository.open({});
    const saved = await reopened.load();
    equal(saved.courses.length, 2);
    deepStrictEqual(saved.courses[0], before.courses[0]);
    equal(saved.inputRevision, before.inputRevision + 1);
    await rejects(reopened.saveRepeatedCourses([
      { ...later, start: minute('19:30', '2026-11-23'), end: minute('20:00', '2026-11-23') },
      { ...later, start: minute('19:30', '2026-11-30'), end: minute('20:00', '2026-11-30'), colorIndex: 9 }
    ]), /CHECK/);
    deepStrictEqual(await reopened.load(), saved);
  });
});

test('整学期录入跳过已有课程、补教师、保留自定义颜色，重启与删除后不重复导入', async () => {
  const { buildSemesterCourses, SEMESTER_COURSE_SET } =
    await import('../entry/src/main/ets/data/SemesterTimetable.ets');
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    const rows = buildSemesterCourses();
    await repo.saveCourse({ ...rows[0], teacher: '', colorIndex: 6, location: '自定义地点' });
    const before = await repo.load();
    equal(await repo.importCoursesOnce(SEMESTER_COURSE_SET, rows), 160);
    const imported = await repo.load();
    equal(imported.courses.length, 161);
    equal(imported.courses[0].teacher, rows[0].teacher);
    equal(imported.courses[0].colorIndex, 6);
    equal(imported.courses[0].location, '自定义地点');
    equal(imported.inputRevision, before.inputRevision + 1);
    const reopened = await PlannerRepository.open({});
    equal(await reopened.importCoursesOnce(SEMESTER_COURSE_SET, rows), -1);
    equal((await reopened.load()).inputRevision, imported.inputRevision);
    await reopened.deleteRecord(RecordKind.Course, imported.courses[0].id);
    equal(await reopened.importCoursesOnce(SEMESTER_COURSE_SET, rows), -1);
    equal((await reopened.load()).courses.length, 160);
  });
});

test('学期课表录入中途失败全部回滚，重试可完整录入', async () => {
  const { buildSemesterCourses, SEMESTER_COURSE_SET } =
    await import('../entry/src/main/ets/data/SemesterTimetable.ets');
  await withStore(async (store) => {
    const repo = await PlannerRepository.open({});
    const rows = buildSemesterCourses();
    const realExecute = store.executeSql.bind(store);
    let inserted = 0;
    store.executeSql = async (sql, args) => {
      if (sql.startsWith('INSERT INTO courses') && ++inserted === 50) throw new Error('injected failure');
      return realExecute(sql, args);
    };
    await rejects(repo.importCoursesOnce(SEMESTER_COURSE_SET, rows), /injected failure/);
    equal((await repo.load()).courses.length, 0);
    equal((await repo.load()).inputRevision, 0);
    store.executeSql = realExecute;
    equal(await repo.importCoursesOnce(SEMESTER_COURSE_SET, rows), 161);
    equal((await repo.load()).courses.length, 161);
  });
});

test('番茄钟开始后锁定时长，暂停可重设本轮并保留累计专注时间', async () => {
  await withStore(async () => {
    let repo = await PlannerRepository.open({});
    await repo.saveTask({ ...tasks[0], id: 0 });
    const pending = await repo.load();
    equal(pending.activeFocus, null);
    await repo.startFocus(pending.tasks[0].id, now, { pomodoroMode: true, pomodoroMinutes: 15 });
    const first = (await repo.load()).activeFocus;
    await rejects(repo.changeFocusTimer(first.id, { pomodoroMode: true, pomodoroMinutes: 45 }, now + MINUTE_MS),
      /先暂停/);
    await rejects(repo.startNextPomodoro(first.id, now + 2 * MINUTE_MS), /先完成/);
    repo = await PlannerRepository.open({});
    const reopened = (await repo.load()).activeFocus;
    equal(reopened.pomodoroMinutes, 15);
    equal(reopened.paused, false);

    await repo.pauseFocus(first.id, now + 3 * MINUTE_MS);
    await repo.changeFocusTimer(first.id, { pomodoroMode: true, pomodoroMinutes: 45 }, now + 8 * MINUTE_MS);
    let saved = await (await PlannerRepository.open({})).load();
    const paused = saved.activeFocus;
    equal(paused.paused, true);
    equal(paused.pomodoroMinutes, 45);
    equal(paused.roundBaseMs, 3 * MINUTE_MS);
    equal(focusElapsedMs(saved.focusSegments, first.id, now + 8 * MINUTE_MS), 3 * MINUTE_MS);
    equal(pomodoroProgress(3 * MINUTE_MS, paused.pomodoroMinutes, paused.roundBaseMs).remainingMs, 45 * MINUTE_MS);

    await repo.resumeFocus(first.id, now + 8 * MINUTE_MS);
    await repo.pauseFocus(first.id, now + 53 * MINUTE_MS);
    await repo.startNextPomodoro(first.id, now + 55 * MINUTE_MS);
    saved = await (await PlannerRepository.open({})).load();
    equal(saved.activeFocus.roundIndex, 2);
    equal(saved.activeFocus.roundBaseMs, 48 * MINUTE_MS);
    equal(saved.activeFocus.paused, false);
    equal(saved.activeFocus.pomodoroMinutes, 45);
    await repo.finishFocus(first.id, now + 57 * MINUTE_MS, 10);
    equal((await repo.load()).activeFocus, null);
    await repo.startFocus(pending.tasks[0].id, now + 58 * MINUTE_MS, { pomodoroMode: true, pomodoroMinutes: 25 });
    equal((await repo.load()).activeFocus.pomodoroMinutes, 25);
  });
});

test('旧版进行中的专注记录升级后保留，并使用默认 25 分钟', async () => {
  await withStore(async (store) => {
    await store.executeSql(`CREATE TABLE focus_sessions (
      id INTEGER PRIMARY KEY, task_id INTEGER NOT NULL, started_at INTEGER NOT NULL,
      initial_remaining INTEGER NOT NULL, active_slot INTEGER UNIQUE, finished_at INTEGER
    )`);
    await store.executeSql(`CREATE TABLE focus_segments (
      id INTEGER PRIMARY KEY, session_id INTEGER NOT NULL, start_ms INTEGER NOT NULL, end_ms INTEGER
    )`);
    await store.executeSql('INSERT INTO focus_sessions VALUES (1, 7, ?, 60, 1, NULL)', [now]);
    await store.executeSql('INSERT INTO focus_segments VALUES (1, 1, ?, NULL)', [now]);
    const repo = await PlannerRepository.open({});
    const current = await repo.load();
    equal(current.activeFocus.taskId, 7);
    equal(current.activeFocus.pomodoroMinutes, 25);
    equal(current.activeFocus.roundIndex, 1);
    equal(current.activeFocus.paused, false);
    equal(focusElapsedMs(current.focusSegments, 1, now + MINUTE_MS), MINUTE_MS);
  });
});

test('番茄钟进度按轮次倒计时，到点归零并支持开启下一轮', () => {
  const start = pomodoroProgress(0, 25);
  equal(start.remainingMs, 25 * MINUTE_MS);
  equal(start.ratio, 0);
  equal(start.completed, false);

  const half = pomodoroProgress(10 * MINUTE_MS, 25);
  equal(half.remainingMs, 15 * MINUTE_MS);
  equal(half.ratio, 0.4);
  equal(half.completed, false);

  const done = pomodoroProgress(27 * MINUTE_MS, 25);
  equal(done.remainingMs, 0);
  equal(done.ratio, 1);
  equal(done.completed, true);

  const nextRound = pomodoroProgress(32 * MINUTE_MS, 25, 27 * MINUTE_MS);
  equal(nextRound.roundElapsedMs, 5 * MINUTE_MS);
  equal(nextRound.remainingMs, 20 * MINUTE_MS);
  equal(nextRound.completed, false);
});

test('历史周复盘、每日柱状图统计、任务耗时占比与按时完成率正确隔离跨周数据', () => {
  const snapshot = blankSnapshot();
  const prevWeek = week - 7 * 1440;
  const nowCurrent = minute('18:00', '2026-11-10') * MINUTE_MS;
  snapshot.tasks = [
    { id: 1, name: '高数作业', deadline: minute('20:00', '2026-11-04'), durationMinutes: 60, priority: Priority.High,
      completedAt: minute('19:00', '2026-11-04') * MINUTE_MS },
    { id: 2, name: '英语复习', deadline: minute('20:00', '2026-11-05'), durationMinutes: 30, priority: Priority.Normal,
      completedAt: minute('21:00', '2026-11-05') * MINUTE_MS },
    { id: 3, name: '实验报告', deadline: minute('20:00', '2026-11-06'), durationMinutes: 45, priority: Priority.Normal,
      completedAt: null },
    { id: 4, name: '本周任务', deadline: minute('20:00', '2026-11-09'), durationMinutes: 60, priority: Priority.Normal,
      completedAt: minute('19:30', '2026-11-09') * MINUTE_MS }
  ];
  snapshot.focusSegments = [
    { sessionId: 1, taskId: 1, startMs: minute('23:40', '2026-11-03') * MINUTE_MS,
      endMs: minute('00:20', '2026-11-04') * MINUTE_MS },
    { sessionId: 2, taskId: 2, startMs: minute('19:00', '2026-11-04') * MINUTE_MS,
      endMs: minute('19:20', '2026-11-04') * MINUTE_MS },
    { sessionId: 3, taskId: 4, startMs: minute('10:00', '2026-11-09') * MINUTE_MS,
      endMs: minute('11:00', '2026-11-09') * MINUTE_MS }
  ];

  const prevReview = weeklyReviewForWeek(snapshot, prevWeek, nowCurrent);
  deepStrictEqual(prevReview.completed.map((t) => t.id), [2, 1]);
  equal(prevReview.totalMs, 60 * MINUTE_MS);

  const stats = weeklyAnalytics(snapshot, prevReview, prevWeek, nowCurrent);
  equal(stats.days.length, 7);
  equal(stats.days[1].totalMs, 20 * MINUTE_MS);
  equal(stats.days[2].totalMs, 40 * MINUTE_MS);
  deepStrictEqual(stats.days[2].segments.map(s => [s.taskId, s.endMs - s.startMs]),
    [[2, 20 * MINUTE_MS], [1, 20 * MINUTE_MS]]);
  equal(stats.days[2].segments[1].startMs, minute('00:00', '2026-11-04') * MINUTE_MS);
  equal(stats.maxDayMs, 40 * MINUTE_MS);
  equal(stats.onTimeCompleted, 1);
  equal(stats.dueTotal, 3);
  equal(Math.round(stats.onTimeRate * 100), 33);
  deepStrictEqual(stats.taskStats.map((s) => [s.taskId, s.totalMs]), [[1, 40 * MINUTE_MS], [2, 20 * MINUTE_MS]]);
});

test('连续学习打卡天数按北京时间自然日计算，支持跨零点与当天未打卡保留昨日连续', () => {
  const seg = (d1, t1, d2, t2) => ({
    sessionId: 1, taskId: 1, startMs: minute(t1, d1) * MINUTE_MS, endMs: minute(t2, d2) * MINUTE_MS
  });
  const segments = [
    seg('2026-11-08', '23:50', '2026-11-09', '00:10'),
    seg('2026-11-10', '10:00', '2026-11-10', '10:30')
  ];
  equal(studyStreakDays(segments, minute('12:00', '2026-11-10') * MINUTE_MS), 3);
  equal(studyStreakDays(segments, minute('09:00', '2026-11-11') * MINUTE_MS), 3);
  equal(studyStreakDays(segments, minute('09:00', '2026-11-12') * MINUTE_MS), 0);
});

test('每周学习目标支持旧库平滑升级、持久化保存与非法值校验，且不使已保存计划失效', async () => {
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    const initial = await repo.load();
    equal(initial.weeklyGoalMinutes, 300);
    await rejects(repo.saveWeeklyGoal(15), /每周学习目标/);
    await rejects(repo.saveWeeklyGoal(20000), /每周学习目标/);
    const plan = generatePlan([], tasks, [free], week, now);
    equal(await repo.savePlan(plan, initial.inputRevision, initial.planGeneration), true);
    await repo.saveWeeklyGoal(480);
    const reopened = await PlannerRepository.open({});
    const loaded = await reopened.load();
    equal(loaded.weeklyGoalMinutes, 480);
    equal(loaded.planGeneration, initial.planGeneration + 1);
    deepStrictEqual(loaded.plan, plan);
    equal(await reopened.savePlan(plan, initial.inputRevision, initial.planGeneration), false);
    equal(loaded.inputRevision, initial.inputRevision);
  });
});

test('千问验证兼容分段密钥，存储失败时保留旧密钥，三个功能共用已验证密钥', async () => {
  const { QwenRequest } = await import('../entry/src/main/ets/data/QwenService.ets');
  const { hasQwenKey, listQwenKeys, maskQwenKey, saveQwenKey, deleteQwenKey, selectQwenKey, readQwenKey } = await import('../entry/src/main/ets/data/QwenKeyStore.ets');
  const storage = Symbol.for('study-planner-test-asset');
  globalThis[storage] = {};
  const network = Symbol.for('study-planner-test-http');
  let status = 200;
  let content = '{"ok":1}';
  const calls = [];
  let closed = 0;
  globalThis[network] = () => ({
    async request(url, options) {
      calls.push({ url, auth: options.header.Authorization, body: JSON.parse(options.extraData) });
      return { responseCode: status, result: JSON.stringify({ choices: [{ finish_reason: 'stop', message: { content } }] }) };
    },
    destroy() { closed++; }
  });
  const client = new QwenRequest();
  const key = 'sk-ws-test.part.sample-A_1';
  try {
    await rejects(client.verify('sk-bad key'), /请粘贴/);
    equal(calls.length, 0);
    await client.verify(key);
    equal(calls[0].auth, 'Bearer ' + key);
    equal(calls[0].body.max_tokens, 16);
    equal(JSON.stringify(calls[0].body).includes(key), false);
    equal(await hasQwenKey(), false);
    equal((await listQwenKeys()).length, 0);
    await saveQwenKey(' ' + key + ' ');
    equal(await hasQwenKey(), true);
    equal(maskQwenKey('sk-abcd'), '••••');
    equal((await listQwenKeys())[0].label, 'sk-ws-••••-A_1');
    equal(await readQwenKey(), key);
    equal(globalThis[storage].saved.get(4), 2);
    equal(globalThis[storage].saved.get(5), 0);
    equal(globalThis[storage].saved.get(6), 0);
    await rejects(saveQwenKey('wrong'), /请粘贴/);
    globalThis[storage].fail = true;
    await rejects(saveQwenKey('sk-test-other'), /密钥未保存/);
    globalThis[storage].fail = false;
    equal(await readQwenKey(), key);
    equal(calls.length, 1);
    status = 401;
    await rejects(client.verify('sk-other'), /访问权限/);
    status = 200;
    content = '{"name":"数学作业","minutes":30}';
    equal((await client.task('数学作业，半小时')).minutes, 30);
    content = '明天继续复习';
    equal(await client.review('{}'), content);
    equal(calls[2].auth, 'Bearer ' + key);
    equal(calls[3].auth, 'Bearer ' + key);
    content = '{"slots":[]}';
    equal(await client.schedule('{"preferences":"上午"}'), content);
    equal(calls[4].auth, 'Bearer ' + key);
    equal(calls[4].body.response_format.type, 'json_object');
    equal(calls[4].body.messages[1].content, '{"preferences":"上午"}');
    equal(closed, 5);
    await saveQwenKey('sk-replacement');
    equal((await listQwenKeys())[1].label, 'sk-••••ment');
    await client.verify('');
    equal(calls[5].auth, 'Bearer sk-replacement');
    await saveQwenKey('sk-replacement');
    let rows = await listQwenKeys();
    equal(rows.length, 2);
    equal(rows[1].selected, true);
    equal(JSON.stringify(rows).includes(key), false);
    await selectQwenKey(rows[0]);
    equal(await readQwenKey(), key);
    await rejects(deleteQwenKey(rows[0]), /已更新/);
    rows = await listQwenKeys();
    equal(rows[0].selected, true);
    await deleteQwenKey(rows[0]);
    equal(await readQwenKey(), 'sk-replacement');
    await saveQwenKey('sk-next-key');
    await deleteQwenKey((await listQwenKeys())[0]);
    equal(await readQwenKey(), 'sk-next-key');
    await deleteQwenKey((await listQwenKeys())[0]);
    equal(await hasQwenKey(), false);
    equal((await listQwenKeys()).length, 0);
    await rejects(client.review('{}'), /AI 配置/);
    equal(calls.length, 6);
  } finally {
    delete globalThis[storage];
    delete globalThis[network];
  }
});

const { buildPlanQuery, smartPreview } = await import('../entry/src/main/ets/logic/SmartPlan.ets');
const proposal = (n, start, minutes = 60, day = 1) => ({ n, day, start, minutes });
const reply = (...slots) => JSON.stringify({ slots });

test('千问排程仅发送可排待办和已扣课空档，尊重建议并补齐遗漏任务', () => {
  const snap = { ...blankSnapshot(), courses: [course], tasks: [
    task(31, '报告', '21:00', 60), task(32, '英语', '21:00', 30),
    task(33, '过期事项', '17:59', 20), { ...tasks[2], completedAt: now }
  ] };
  const query = buildPlanQuery(snap, week, now, '  报告放晚上八点 ');
  const payload = JSON.parse(query.payload);
  equal(payload.preferences, '报告放晚上八点');
  deepStrictEqual(payload.free.slice(0, 2), ['1 18:00-19:00', '1 20:00-21:00']);
  deepStrictEqual(query.ids, [31, 32]);
  for (const hidden of ['软件工程', '301 教室', '过期事项', '程序设计作业']) {
    equal(query.payload.includes(hidden), false);
  }
  const original = structuredClone(snap);
  const result = smartPreview(snap, week, now, query, reply(proposal(1, '20:00'), proposal(99, '18:00')));
  deepStrictEqual(result.plan.scheduled.map(x => [x.taskId, formatTime(x.start)]), [[32, '18:00'], [31, '20:00']]);
  equal(result.plan.unscheduled[0].reason, UnscheduledReason.Overdue);
  equal(result.summary.includes('采纳 1 项'), true);
  deepStrictEqual(snap, original);
});

test('AI 不能越过截止时间、课程、作息、当前时间或伪造任务和时长', () => {
  const snap = { ...blankSnapshot(), tasks: [tasks[0]], courses: [course] };
  const query = buildPlanQuery(snap, week, now, '');
  for (const slot of [proposal(1, '19:00'), proposal(1, '20:00'), proposal(1, '07:00'),
    proposal(1, '17:59'), proposal(2, '18:30'), proposal(1, '18:30', 30), proposal(1, '18:30', 60, 8),
    proposal(1, '18:30', -60), proposal(1, '24:00'), null]) {
    const { plan, summary } = smartPreview(snap, week, now, query, reply(slot));
    equal(summary.includes('本地预览'), true);
    equal(plan.scheduled.length, 1);
    equal(plan.scheduled[0].start, minute('18:00'));
  }
  throws(() => smartPreview(snap, week, now, query, 'bad'), /有效时段/);
  throws(() => smartPreview(snap, week, now, query, '{"slots":{}}'), /有效时段/);
  const delayed = smartPreview(snap, week, now + 1, query, reply(proposal(1, '18:00')));
  equal(delayed.plan.scheduled.length, 0);
  equal(delayed.plan.unscheduled[0].durationMinutes, 60);
});

test('AI 分段必须完整且互不重叠，已锁定的部分不重复分配', () => {
  const locked = { taskId: 7, name: '复习', start: minute('18:00'), end: minute('18:30'),
    durationMinutes: 30, locked: true };
  const snap = { ...blankSnapshot(), tasks: [{ ...task(7, '复习', '21:00', 120), allowSplit: true, remainingMinutes: 90 }],
    plan: { weekStart: week, scheduled: [locked], unscheduled: [] } };
  const query = buildPlanQuery(snap, week, now, '');
  equal(JSON.parse(query.payload).tasks[0].hours, 1);
  const result = smartPreview(snap, week, now, query, reply(proposal(1, '20:00')));
  deepStrictEqual(result.plan.scheduled.map(x => formatTime(x.start)), ['18:00', '20:00']);
  deepStrictEqual(result.plan.scheduled[0], locked);
  for (const invalidSlot of [proposal(1, '19:15'), proposal(1, '18:00'), proposal(1, '20:00', 30)]) {
    const invalid = smartPreview(snap, week, now, query, reply(invalidSlot));
    deepStrictEqual(invalid.plan.scheduled.map(x => formatTime(x.start)), ['18:00', '19:00']);
  }
});

test('16:27 发起 AI 排程，模型返回零散分钟或不建议时只补排整点小时格', () => {
  const at = minute('16:27') * MINUTE_MS;
  const snap = { ...blankSnapshot(), tasks: [task(1, '1', '21:00', 60), task(2, '2', '21:00', 60),
    task(3, '3', '21:00', 15)] };
  const query = buildPlanQuery(snap, week, at, '');
  const data = JSON.parse(query.payload);
  deepStrictEqual(data.free.slice(0, 5), ['1 17:00-18:00', '1 18:00-19:00', '1 19:00-20:00',
    '1 20:00-21:00', '2 08:00-09:00']);
  deepStrictEqual(data.tasks.map(t => t.hours), [1, 1, 1]);
  for (const response of [reply(), reply(proposal(1, '16:27'), proposal(2, '17:37'), proposal(3, '19:00', 15))]) {
    const { plan } = smartPreview(snap, week, at, query, response);
    deepStrictEqual(plan.scheduled.map(x => [formatTime(x.start), formatTime(x.end), x.durationMinutes]),
      [['17:00', '18:00', 60], ['18:00', '19:00', 60], ['19:00', '20:00', 60]]);
    equal(snap.tasks[2].durationMinutes, 15);
  }
  const delayed = smartPreview(snap, week, minute('17:00') * MINUTE_MS + 1, query, reply(proposal(1, '17:00')));
  equal(delayed.plan.scheduled[0].start, minute('18:00'));
  equal(delayed.plan.scheduled[2].end, minute('21:00'));
});

test('90 分钟任务预留两格，非分段必须连续，允许分段时可以跨过课程', () => {
  const at = minute('16:00') * MINUTE_MS;
  const snap = { ...blankSnapshot(), tasks: [task(1, '复习', '21:00', 90)],
    courses: [{ ...course, start: minute('17:45'), end: minute('18:15') }] };
  for (const split of [false, true]) {
    snap.tasks[0].allowSplit = split;
    const query = buildPlanQuery(snap, week, at, '');
    equal(JSON.parse(query.payload).tasks[0].hours, 2);
    for (const response of [reply(), reply(proposal(1, '16:00'), proposal(1, '19:00'))]) {
      const { plan } = smartPreview(snap, week, at, query, response);
      deepStrictEqual(plan.scheduled.map(x => formatTime(x.start)), split ? ['16:00', '19:00'] : ['19:00', '20:00']);
      deepStrictEqual(plan.scheduled.map(x => x.durationMinutes), [60, 60]);
    }
    snap.tasks[0].deadline = minute('20:59');
    const fail = smartPreview(snap, week, at, query, reply(proposal(1, '19:00'), proposal(1, '20:00')));
    if (!split) {
      equal(fail.plan.scheduled.length, 0);
      equal(fail.plan.unscheduled[0].durationMinutes, 90);
    }
    snap.tasks[0].deadline = minute('21:00');
  }
});

test('已锁定的整点小时能覆盖短任务，并保留长任务的连续性', () => {
  const snap = { ...blankSnapshot(), tasks: [task(1, '阅读', '21:00', 15), task(2, '数学', '21:00', 90)],
    plan: { weekStart: week, unscheduled: [], scheduled: [
      {taskId: 1, name: '阅读', start: minute('18:00'), end: minute('19:00'), durationMinutes: 60, locked: true},
      {taskId: 2, name: '数学', start: minute('20:00'), end: minute('21:00'), durationMinutes: 60, locked: true}
    ] } };
  const at = minute('16:27') * MINUTE_MS;
  const query = buildPlanQuery(snap, week, at, '');
  deepStrictEqual(query.ids, [2]);
  const { plan } = smartPreview(snap, week, at, query, reply(proposal(1, '17:00')));
  deepStrictEqual(plan.scheduled.map(x => [x.taskId, formatTime(x.start), !!x.locked]),
    [[1, '18:00', true], [2, '19:00', false], [2, '20:00', true]]);
  equal(plan.unscheduled.length, 0);
});

test('千问建议占用紧急任务的唯一空档时保留本地方案', () => {
  const snap = { ...blankSnapshot(), tasks: [task(5, '紧急', '19:00', 60), task(6, '复习', '21:00', 60)] };
  const query = buildPlanQuery(snap, week, now, '');
  const result = smartPreview(snap, week, now, query, reply(proposal(2, '18:00')));
  equal(result.summary.includes('改用本地'), true);
  deepStrictEqual(result.plan.scheduled.map(x => x.taskId), [5, 6]);
  equal(result.plan.unscheduled.length, 0);
});

test('空周或无可排任务不发请求，周次或版本变化后拒绝旧回复', () => {
  throws(() => buildPlanQuery(blankSnapshot(), week, now, ''), /没有需要排程/);
  const snap = { ...blankSnapshot(), tasks };
  throws(() => buildPlanQuery(snap, week, now + 7 * 86400000, ''), /没有可用/);
  const query = buildPlanQuery(snap, week, now, '');
  for (const edit of [{ inputRevision: 2 }, { planGeneration: 2 }]) {
    throws(() => smartPreview({ ...snap, ...edit }, week, now, query, reply()), /变更/);
  }
  throws(() => smartPreview(snap, week + 10080, now, query, reply()), /变更/);
});

test('AI 跨日排程只在确认后入库，重开仍可手动锁定', async () => {
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    await repo.saveTask({ ...task(0, '实验', '21:00', 60), deadline: minute('12:00', '2026-11-10') });
    const snap = await repo.load();
    const query = buildPlanQuery(snap, week, now, '周二上午');
    const { plan } = smartPreview(snap, week, now, query, reply(proposal(1, '10:00', 60, 2)));
    equal((await repo.load()).plan, null);
    equal(await repo.savePlan(plan, query.revision, query.generation), true);
    equal(await repo.savePlan(plan, query.revision, query.generation), false);
    const reopened = await PlannerRepository.open({});
    const row = (await reopened.load()).plan.scheduled[0];
    equal(row.start, minute('10:00', '2026-11-10'));
    equal(row.locked === true, false);
    equal(await reopened.setPlanItemLocked(week, row.taskId, row.start, row.end, true, query.revision), true);
  });
});

test('周课表合并课程和学习安排，重叠并排，半小时占用也不显示空闲', async () => {
  const { timetableData } = await import('../entry/src/main/ets/logic/Timetable.ets');
  const rows = [{...course, start: minute('10:15'), end: minute('12:00')}];
  const study = [{taskId: 1, name: '阅读', start: minute('10:00'), end: minute('11:00'), durationMinutes: 60},
    {taskId: 2, name: '复习', locked: true, start: minute('13:00'), end: minute('13:30'), durationMinutes: 30}];
  const snap = {...blankSnapshot(), courses: rows, tasks, plan: {weekStart: week, scheduled: study, unscheduled: []}};
  const before = structuredClone(snap);
  const at = minute('08:01') * MINUTE_MS;
  const data = timetableData(rows, week, study, at);
  const mondayData = data.days[0];
  equal(mondayData.items[0].laneCount, 2);
  equal(mondayData.study[0].laneCount, 2);
  equal(mondayData.study[0].lane === mondayData.items[0].lane, false);
  equal(mondayData.study[1].task.locked, true);
  equal(mondayData.study[1].laneCount, 1);
  deepStrictEqual(mondayData.freeHours, [9, 12, 14, 15, 16, 17, 18, 19, 20]);
  for (const day of data.days) {
    deepStrictEqual(day.freeHours, freeStudySlots(snap, week, day.date, at).map(x => (x.start - day.date) / 60));
  }
  deepStrictEqual(snap, before);
});

test('周课表切换预览与已保存安排时空闲格同步变化，过滤其他周和已完成任务', async () => {
  const { timetableData } = await import('../entry/src/main/ets/logic/Timetable.ets');
  const { scheduledForWeek } = await import('../entry/src/main/ets/logic/FreeTime.ets');
  const item = {taskId: 1, name: '阅读', start: minute('19:00'), end: minute('20:00'), durationMinutes: 60};
  const snap = {...blankSnapshot(), tasks, plan: {weekStart: week, scheduled: [item], unscheduled: []}};
  const preview = {weekStart: week, scheduled: [{...item, start: minute('20:00'), end: minute('21:00')}], unscheduled: []};
  const day = plan => timetableData([], week, scheduledForWeek(snap, week, plan), now).days[0];
  deepStrictEqual(day().freeHours, [18, 20]);
  deepStrictEqual(day(preview).freeHours, [18, 19]);
  deepStrictEqual(day().freeHours, [18, 20]);
  equal(scheduledForWeek(snap, week + 7 * 1440).length, 0);
  snap.tasks = [{...tasks[0], completedAt: now}];
  deepStrictEqual(day().freeHours, [18, 19, 20]);
  equal(day().study.length, 0);
});

test('AI 排程支持直接识别输入中的新任务，兼容单数小时，确认保存时与计划原子入库', async () => {
  const { scheduledForWeek } = await import('../entry/src/main/ets/logic/FreeTime.ets');
  const nextWeek = week + 7 * 1440;
  await withStore(async () => {
    const repo = await PlannerRepository.open({});
    const emptySnap = await repo.load();
    // 任务列表为空时，输入新任务需求也允许发起排程；仅输入纯偏好且未识别出任务则提示
    const query = buildPlanQuery(emptySnap, nextWeek, now, '高数作业安排在周一上午');
    deepStrictEqual(query.ids, []);
    throws(() => smartPreview(emptySnap, nextWeek, now, query, JSON.stringify({ newTasks: [], slots: [] })), /未识别到可排程的任务/);

    const aiReply = JSON.stringify({
      newTasks: [{ n: 1, name: '高数作业', minutes: 60, deadline: null, priority: '高', split: false }],
      slots: [{ n: 1, day: 1, start: '9:00', minutes: 60 }]
    });
    const result = smartPreview(emptySnap, nextWeek, now, query, aiReply);
    equal(result.newTasks.length, 1);
    equal(result.newTasks[0].id < 0, true);
    equal(result.newTasks[0].name, '高数作业');
    equal(result.newTasks[0].priority, Priority.High);
    equal(result.plan.scheduled.length, 1);
    equal(result.plan.scheduled[0].name, '高数作业');
    equal(formatDate(result.plan.scheduled[0].start), '2026-11-16');
    equal(formatTime(result.plan.scheduled[0].start), '09:00');
    equal(result.summary.includes('已识别 1 项新任务'), true);
    equal(result.summary.includes('采纳 1 项'), true);

    // 预览阶段课表需携带 extraTasks 才展示新任务，未保存时不写入数据库
    equal(scheduledForWeek(emptySnap, nextWeek, result.plan).length, 0);
    equal(scheduledForWeek(emptySnap, nextWeek, result.plan, result.newTasks).length, 1);
    equal((await repo.load()).tasks.length, 0);

    // 确认保存后新任务和周计划同步入库，临时负数 ID 映射为真实正数 ID，且计划不标记待调整
    equal(await repo.savePlan(result.plan, query.revision, query.generation, true, result.newTasks), true);
    const saved = await repo.load();
    equal(saved.tasks.length, 1);
    equal(saved.tasks[0].name, '高数作业');
    equal(saved.tasks[0].id > 0, true);
    equal(saved.plan.scheduled.length, 1);
    equal(saved.plan.scheduled[0].taskId, saved.tasks[0].id);
    equal(saved.inputRevision, saved.planRevision);
    equal(scheduledForWeek(saved, nextWeek).length, 1);
  });
});

test('AI 排程中已有任务与新任务混合排程，不重复创建同名任务，保存失败时整批回滚', async () => {
  const nextWeek = week + 7 * 1440;
  await withStore(async (store) => {
    const repo = await PlannerRepository.open({});
    await repo.saveTask({ id: 0, name: '英语复习', deadline: nextWeek + 6 * 1440 + 1200,
      durationMinutes: 60, priority: Priority.Normal });
    const snap = await repo.load();
    const query = buildPlanQuery(snap, nextWeek, now, '高数作业安排在周一上午，英语复习排在周二上午');
    deepStrictEqual(query.ids, [snap.tasks[0].id]);
    const aiReply = JSON.stringify({
      newTasks: [
        { n: 2, name: '高数作业', minutes: 60, priority: '普通' },
        { n: 3, name: '英语复习', minutes: 60, priority: '高' }
      ],
      slots: [
        { n: 2, day: 1, start: '09:00', minutes: 60 },
        { n: 1, day: 2, start: '10:00', minutes: 60 },
        { n: 3, day: 2, start: '10:00', minutes: 60 }
      ]
    });
    const result = smartPreview(snap, nextWeek, now, query, aiReply);
    equal(result.newTasks.length, 1);
    equal(result.newTasks[0].name, '高数作业');
    deepStrictEqual(result.plan.scheduled.map(x => [x.name, formatDate(x.start), formatTime(x.start)]), [
      ['高数作业', '2026-11-16', '09:00'],
      ['英语复习', '2026-11-17', '10:00']
    ]);

    // 注入失败验证新任务和计划一起回滚
    await rejects(repo.savePlan({ ...result.plan, scheduled: [{ ...result.plan.scheduled[0], taskId: -99 }] },
      query.revision, query.generation, true, result.newTasks), /未保存的新任务/);
    const rolledBack = await repo.load();
    equal(rolledBack.tasks.length, 1);
    equal(rolledBack.plan, null);
    equal(rolledBack.inputRevision, snap.inputRevision);
  });
});

test('AI 学习复盘汇总预计算剩余目标与天数，结构化解析兼容 JSON 与纯文本兜底', async () => {
  const { parseReviewSummary, weekTotals } = await import('../entry/src/main/ets/data/QwenService.ets');
  const snapshot = blankSnapshot();
  snapshot.focusSegments = [{ sessionId: 1, taskId: 1, startMs: now - 11000, endMs: now }];
  const data = weeklyReviewForWeek(snapshot, week, now);
  const stats = weeklyAnalytics(snapshot, data, week, now);
  const payload = JSON.parse(weekTotals(week, Math.floor(now / MINUTE_MS), 300, 1, data, stats));
  equal(payload.studyMinutes, 0);
  equal(payload.remainingGoalMinutes, 300);
  equal(payload.remainingDays, 7);

  deepStrictEqual(
    parseReviewSummary('{"headline":"迈出第一步超棒，本周刚起航","tips":["今晚先试着专注25分钟","接下来每天轻松学45分钟","多余第三条"],"quote":"慢慢来，每一点坚持都在发光。"}'),
    { headline: '迈出第一步超棒，本周刚起航', tips: ['今晚先试着专注25分钟', '接下来每天轻松学45分钟'], quote: '慢慢来，每一点坚持都在发光。' }
  );
  deepStrictEqual(
    parseReviewSummary('1. 本周已经开始行动啦\n- 先完成一轮番茄钟\n2. 拆分为每日45分钟'),
    { headline: '本周已经开始行动啦', tips: ['先完成一轮番茄钟', '拆分为每日45分钟'], quote: '' }
  );
});

test('AI 专注拆解正确归整番茄时长、微步骤与纯文本兜底', async () => {
  const { parseFocusPlan } = await import('../entry/src/main/ets/data/QwenService.ets');
  deepStrictEqual(
    parseFocusPlan('{"recommendedMinutes":40,"encouragement":"一步步来，先搞定第一项！","steps":["梳理核心演示流程","检查排程边界用例","过一遍答辩话术","核对界面细节","多余第五步"]}', 25),
    { recommendedMinutes: 45, encouragement: '一步步来，先搞定第一项！',
      steps: ['梳理核心演示流程', '检查排程边界用例', '过一遍答辩话术', '核对界面细节'] }
  );
  deepStrictEqual(
    parseFocusPlan('1. 打开题目与笔记\n2. 列出核心公式\n3. 完成前两道例题', 15),
    { recommendedMinutes: 15, encouragement: '', steps: ['打开题目与笔记', '列出核心公式', '完成前两道例题'] }
  );
  throws(() => parseFocusPlan('{"steps":[]}', 25), /未能拆解/);
  throws(() => parseFocusPlan('{"encouragement":"加油"}', 25), /未能拆解/);
  const { parseReviewSummary } = await import('../entry/src/main/ets/data/QwenService.ets');
  throws(() => parseReviewSummary('{}'), /有效/);
  throws(() => parseReviewSummary('{"headline":"","tips":[]}'), /有效/);
  deepStrictEqual(
    parseReviewSummary('{"headline":"","tips":["今晚先专注25分钟","保持节奏"],"quote":"稳步前进"}'),
    { headline: '今晚先专注25分钟', tips: ['保持节奏'], quote: '稳步前进' }
  );
});

test('AI 局部修改部分任务时，保留其他未修改任务的原有已保存时段且不被打乱', async () => {
  const { comparePlanTimes } = await import('../entry/src/main/ets/logic/PlanChanges.ets');
  const tue = '2026-11-10';
  const wed = '2026-11-11';
  const thu = '2026-11-12';
  const fri = '2026-11-13';
  const at = minute('08:30', tue) * MINUTE_MS;
  const dueSun = minute('23:59', '2026-11-15');
  const tMath = { id: 1, name: '高数模拟卷', deadline: dueSun, durationMinutes: 90, remainingMinutes: 90,
    priority: Priority.High, allowSplit: true };
  const tReport = { id: 2, name: '完善课设报告', deadline: dueSun, durationMinutes: 30, remainingMinutes: 30,
    priority: Priority.Normal };
  const tNet = { id: 3, name: '计算机网络', deadline: dueSun, durationMinutes: 60, remainingMinutes: 60,
    priority: Priority.Normal };
  const tTest = { id: 4, name: '软件测试用例', deadline: dueSun, durationMinutes: 60, remainingMinutes: 60,
    priority: Priority.Normal };
  const tEng = { id: 5, name: '英语词汇自测', deadline: dueSun, durationMinutes: 25, remainingMinutes: 25,
    priority: Priority.Normal };

  const savedPlan = {
    weekStart: week,
    scheduled: [
      { taskId: 1, name: '高数模拟卷', durationMinutes: 60, start: minute('09:00', tue), end: minute('10:00', tue) },
      { taskId: 2, name: '完善课设报告', durationMinutes: 30, start: minute('14:00', tue), end: minute('14:30', tue) },
      { taskId: 3, name: '计算机网络', durationMinutes: 60, start: minute('09:00', wed), end: minute('10:00', wed) },
      { taskId: 4, name: '软件测试用例', durationMinutes: 60, start: minute('09:00', fri), end: minute('10:00', fri) }
    ],
    unscheduled: []
  };
  const snap = { ...blankSnapshot(), tasks: [tMath, tReport, tNet, tTest, tEng], plan: savedPlan };
  const query = buildPlanQuery(snap, week, at, '把高数模拟卷和英语词汇自测安排在周四上午，其他安排时间不变');
  const payload = JSON.parse(query.payload);
  // 请求体携带各任务现有时段 current，供模型感知已有安排
  const reportInfo = payload.tasks.find((item) => item.name === '完善课设报告');
  deepStrictEqual(reportInfo.current, ['2 14:00-14:30']);
  const testInfo = payload.tasks.find((item) => item.name === '软件测试用例');
  deepStrictEqual(testInfo.current, ['5 09:00-10:00']);

  // 模型只返回要调整的「高数模拟卷」（补剩余1小时）和「英语词汇自测」，省略未修改任务
  const mathN = payload.tasks.find((item) => item.name === '高数模拟卷').n;
  const engN = payload.tasks.find((item) => item.name === '英语词汇自测').n;
  const aiReply = JSON.stringify({
    newTasks: [],
    slots: [
      { n: mathN, day: 4, start: '09:00', minutes: 60 },
      { n: engN, day: 4, start: '10:00', minutes: 60 }
    ]
  });
  const result = smartPreview(snap, week, at, query, aiReply);
  const byId = (id) => result.plan.scheduled.filter((s) => s.taskId === id)
    .map((s) => [formatDate(s.start), formatTime(s.start), formatTime(s.end)]);
  // 未提及的 3 项原有安排分秒未动（包括 30 分钟的完善课设报告！）
  deepStrictEqual(byId(2), [[tue, '14:00', '14:30']]);
  deepStrictEqual(byId(3), [[wed, '09:00', '10:00']]);
  deepStrictEqual(byId(4), [[fri, '09:00', '10:00']]);
  // 高数模拟卷保留周二 09:00 并把剩余 30 分钟排入周四 09:00，英语词汇自测排入周四 10:00
  deepStrictEqual(byId(1), [[tue, '09:00', '10:00'], [thu, '09:00', '10:00']]);
  deepStrictEqual(byId(5), [[thu, '10:00', '11:00']]);
  equal(result.summary.includes('保留 3 项原有安排'), true);

  // 即使模型在回复中重复输出了未修改的 30 分钟任务（14:00-15:00），也应保持原 14:00-14:30 不变且不产生误报变化
  const reportN = payload.tasks.find((item) => item.name === '完善课设报告').n;
  const netN = payload.tasks.find((item) => item.name === '计算机网络').n;
  const echoReply = JSON.stringify({
    newTasks: [],
    slots: [
      { n: reportN, day: 2, start: '14:00', minutes: 60 },
      { n: netN, day: 3, start: '09:00', minutes: 60 },
      { n: engN, day: 4, start: '10:00', minutes: 60 }
    ]
  });
  const echoResult = smartPreview(snap, week, at, query, echoReply);
  const echoById = (id) => echoResult.plan.scheduled.filter((s) => s.taskId === id)
    .map((s) => [formatDate(s.start), formatTime(s.start), formatTime(s.end)]);
  deepStrictEqual(echoById(2), [[tue, '14:00', '14:30']]);
  deepStrictEqual(echoById(3), [[wed, '09:00', '10:00']]);
  deepStrictEqual(echoById(5), [[thu, '10:00', '11:00']]);
  const diffs = comparePlanTimes(savedPlan, echoResult.plan);
  equal(diffs.some((d) => d.taskId === 2 || d.taskId === 3 || d.taskId === 4), false);

  // 对调两项任务时段时，两者互换成功，其他未提及任务保持原位
  const swapQuery = buildPlanQuery(snap, week, at, '把计算机网络和软件测试用例的时段互换');
  const swapPayload = JSON.parse(swapQuery.payload);
  const swapNetN = swapPayload.tasks.find((item) => item.name === '计算机网络').n;
  const swapTestN = swapPayload.tasks.find((item) => item.name === '软件测试用例').n;
  const swapResult = smartPreview(snap, week, at, swapQuery, JSON.stringify({
    newTasks: [],
    slots: [
      { n: swapNetN, day: 5, start: '09:00', minutes: 60 },
      { n: swapTestN, day: 3, start: '09:00', minutes: 60 }
    ]
  }));
  const swapById = (id) => swapResult.plan.scheduled.filter((s) => s.taskId === id)
    .map((s) => [formatDate(s.start), formatTime(s.start), formatTime(s.end)]);
  deepStrictEqual(swapById(3), [[fri, '09:00', '10:00']]);
  deepStrictEqual(swapById(4), [[wed, '09:00', '10:00']]);
  deepStrictEqual(swapById(2), [[tue, '14:00', '14:30']]);
});
