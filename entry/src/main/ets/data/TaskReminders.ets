import { abilityAccessCtrl } from '@kit.AbilityKit';
import type { common, Permissions } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import type { BusinessError } from '@kit.BasicServicesKit';
import { calendarManager } from '@kit.CalendarKit';
import { MINUTE_MS } from '../logic/BeijingTime';
import { isTaskReminderLead, taskReminderIsFuture } from '../logic/TaskReminder';
import type { Task } from '../model/PlannerModels';

const READ_CALENDAR: Permissions = 'ohos.permission.READ_CALENDAR';
const WRITE_CALENDAR: Permissions = 'ohos.permission.WRITE_CALENDAR';
const PERMISSION_MESSAGE = '请在系统设置中允许学程读取和写入日历，再重试。';
const ACCOUNT: calendarManager.CalendarAccount = {
  name: 'com.studyplanner.mobile.task-deadlines',
  type: calendarManager.CalendarType.LOCAL,
  displayName: '学程截止提醒'
};
const IDENTIFIER_PREFIX = 'com.studyplanner.mobile.task-deadline.';
const REGISTRY_NAME = 'task_reminder_registry';

export class TaskReminders {
  // Serialize reads and writes across ability instances so a retry can find an already-created event.
  private static pending: Promise<void> = Promise.resolve();
  private context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  load(taskId: number): Promise<number> {
    return this.run(async (): Promise<number> => {
      if (!this.hasPermission(READ_CALENDAR)) {
        await this.requirePermissionForKnownTask(taskId);
        return 0;
      }
      const calendar = await this.findCalendar(false);
      const events = await this.taskEvents(calendar, taskId);
      return events.length === 0 ? 0 : this.leadMinutes(events[0]);
    });
  }

  save(task: Task, leadMinutes: number): Promise<void> {
    if (leadMinutes === 0) {
      return this.remove(task.id);
    }
    return this.run(async (): Promise<void> => {
      if (!isTaskReminderLead(leadMinutes)) {
        throw new Error('请选择提前 1 小时或提前 1 天提醒。');
      }
      if (task.completedAt !== null && task.completedAt !== undefined) {
        throw new Error('已完成的任务无法设置截止提醒。');
      }
      this.requireFutureTrigger(task, leadMinutes);
      await this.requestCalendarPermissions();
      const calendar = await this.findCalendar(true);
      if (calendar === undefined) {
        throw new Error('无法创建学程日历，请稍后重试。');
      }
      const events = await this.taskEvents(calendar, task.id);
      if (events.length === 0) {
        // Keep a local marker before writing to Calendar Kit so permission loss after restart is detectable.
        await this.setKnownTask(task.id, true);
      }
      // Permission prompts and Calendar Kit calls may take the user past the selected reminder time.
      this.requireFutureTrigger(task, leadMinutes);
      if (events.length === 0) {
        await calendar.addEvent(this.makeEvent(task, leadMinutes));
      } else {
        await this.updateIfChanged(calendar, events[0], task, leadMinutes);
        await this.deleteEvents(calendar, events.slice(1));
      }
    });
  }

  sync(task: Task): Promise<boolean> {
    return this.run(async (): Promise<boolean> => {
      const calendar = await this.calendarForExistingTask(task.id);
      if (calendar === undefined) {
        return false;
      }
      const events = await this.taskEvents(calendar, task.id);
      if (events.length === 0) {
        return false;
      }
      return this.syncEvents(calendar, events, task);
    });
  }

  remove(taskId: number): Promise<void> {
    return this.run(async (): Promise<void> => {
      const calendar = await this.calendarForExistingTask(taskId);
      if (calendar !== undefined) {
        const events = await this.taskEvents(calendar, taskId);
        await this.deleteEvents(calendar, events);
        await this.setKnownTask(taskId, false);
      }
    });
  }

  reconcile(tasks: Task[]): Promise<void> {
    return this.run(async (): Promise<void> => {
      if (!this.hasCalendarPermissions()) {
        return;
      }
      const calendar = await this.findCalendar(false);
      if (calendar === undefined) {
        return;
      }
      const tasksById = new Map<number, Task>();
      tasks.forEach((task: Task) => tasksById.set(task.id, task));
      const eventsByTask = new Map<number, calendarManager.Event[]>();
      for (const event of await this.readEvents(calendar)) {
        const taskId = this.eventTaskId(event);
        if (taskId > 0) {
          const existing = eventsByTask.get(taskId);
          if (existing === undefined) {
            eventsByTask.set(taskId, [event]);
          } else {
            existing.push(event);
          }
        }
      }
      for (const taskId of eventsByTask.keys()) {
        const events = eventsByTask.get(taskId);
        if (events !== undefined) {
          const task = tasksById.get(taskId);
          if (task === undefined) {
            await this.deleteEvents(calendar, events);
            await this.setKnownTask(taskId, false);
          } else {
            await this.syncEvents(calendar, events, task);
          }
        }
      }
    });
  }

  private run<T>(work: () => Promise<T>): Promise<T> {
    const result = TaskReminders.pending.then(work).catch((error: BusinessError) => {
      if (error?.code === 201) {
        throw new Error(PERMISSION_MESSAGE);
      }
      if (error?.code === 801) {
        throw new Error('此设备不支持系统日历提醒。');
      }
      throw new Error(error?.message || '系统日历操作失败，请重试。');
    });
    TaskReminders.pending = result.then((): void => {}, (): void => {});
    return result;
  }

  private hasPermission(permission: Permissions): boolean {
    const status = abilityAccessCtrl.createAtManager()
      .checkAccessTokenSync(this.context.applicationInfo.accessTokenId, permission);
    return status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
  }

  private hasCalendarPermissions(): boolean {
    return this.hasPermission(READ_CALENDAR) && this.hasPermission(WRITE_CALENDAR);
  }

  private async requestCalendarPermissions(): Promise<void> {
    const missing: Permissions[] = [];
    if (!this.hasPermission(READ_CALENDAR)) {
      missing.push(READ_CALENDAR);
    }
    if (!this.hasPermission(WRITE_CALENDAR)) {
      missing.push(WRITE_CALENDAR);
    }
    if (missing.length > 0) {
      await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(this.context, missing);
    }
    if (!this.hasCalendarPermissions()) {
      throw new Error(PERMISSION_MESSAGE);
    }
  }

  private async requirePermissionForKnownTask(taskId: number): Promise<void> {
    const registry = await preferences.getPreferences(this.context, { name: REGISTRY_NAME });
    if (await registry.has(`${taskId}`)) {
      throw new Error(PERMISSION_MESSAGE);
    }
  }

  private async setKnownTask(taskId: number, known: boolean): Promise<void> {
    const registry = await preferences.getPreferences(this.context, { name: REGISTRY_NAME });
    const key = `${taskId}`;
    if (await registry.has(key) === known) {
      return;
    }
    if (known) {
      await registry.put(key, true);
    } else {
      await registry.delete(key);
    }
    await registry.flush();
  }

  private async calendarForExistingTask(taskId: number): Promise<calendarManager.Calendar | undefined> {
    if (!this.hasPermission(READ_CALENDAR)) {
      await this.requirePermissionForKnownTask(taskId);
      return undefined;
    }
    const calendar = await this.findCalendar(false);
    if (calendar === undefined) {
      await this.setKnownTask(taskId, false);
    }
    return calendar;
  }

  private async findCalendar(create: boolean): Promise<calendarManager.Calendar | undefined> {
    if (!canIUse('SystemCapability.Applications.CalendarData')) {
      throw new Error('此设备不支持系统日历提醒。');
    }
    const manager = calendarManager.getCalendarManager(this.context);
    const calendars = await manager.getAllCalendars();
    for (const calendar of calendars) {
      const account = calendar.getAccount();
      if (account.name === ACCOUNT.name && account.type === ACCOUNT.type) {
        return calendar;
      }
    }
    if (create) {
      return manager.createCalendar(ACCOUNT);
    }
    return undefined;
  }

  private async readEvents(calendar: calendarManager.Calendar): Promise<calendarManager.Event[]> {
    const events: calendarManager.Event[] = [];
    const idsWithoutIdentifier: number[] = [];
    for (const event of await calendar.getEvents()) {
      if (event.identifier !== undefined && event.identifier.length > 0) {
        events.push(event);
      } else if (event.id !== undefined) {
        idsWithoutIdentifier.push(event.id);
      }
    }
    // API 12–19 omit identifier from the default projection. Query only IDs from this calendar.
    for (let offset = 0; offset < idsWithoutIdentifier.length; offset += 200) {
      const filter = calendarManager.EventFilter.filterById(idsWithoutIdentifier.slice(offset, offset + 200));
      const identified = await calendar.getEvents(filter, ['id', 'identifier', 'type', 'title', 'startTime', 'endTime',
        'isAllDay', 'reminderTime']);
      events.push(...identified);
    }
    return events;
  }

  private async taskEvents(calendar: calendarManager.Calendar | undefined, taskId: number):
    Promise<calendarManager.Event[]> {
    const events = calendar === undefined ? [] : (await this.readEvents(calendar))
      .filter((event: calendarManager.Event): boolean => this.eventTaskId(event) === taskId);
    await this.setKnownTask(taskId, events.length > 0);
    return events;
  }

  private eventTaskId(event: calendarManager.Event): number {
    const identifier = event.identifier;
    if (event.id === undefined || identifier === undefined || !identifier.startsWith(IDENTIFIER_PREFIX)) {
      return 0;
    }
    const taskId = Number(identifier.substring(IDENTIFIER_PREFIX.length));
    return Number.isSafeInteger(taskId) && taskId > 0 && identifier === `${IDENTIFIER_PREFIX}${taskId}` ? taskId : 0;
  }

  private leadMinutes(event: calendarManager.Event): number {
    const times = event.reminderTime;
    return times !== undefined && times.length > 0 && isTaskReminderLead(times[0]) ? times[0] : 0;
  }

  private requireFutureTrigger(task: Task, leadMinutes: number): void {
    if (!taskReminderIsFuture(task.deadline, leadMinutes, Date.now())) {
      throw new Error('所选提醒时间已过，请调整截止时间或选择更短的提前时间。');
    }
  }

  private makeEvent(task: Task, leadMinutes: number): calendarManager.Event {
    const startTime = task.deadline * MINUTE_MS;
    return {
      type: calendarManager.EventType.NORMAL,
      title: `任务截止：${task.name}`,
      startTime: startTime,
      endTime: startTime + MINUTE_MS,
      isAllDay: false,
      timeZone: 'Asia/Shanghai',
      identifier: `${IDENTIFIER_PREFIX}${task.id}`,
      reminderTime: [leadMinutes]
    };
  }

  private async updateIfChanged(calendar: calendarManager.Calendar, existing: calendarManager.Event, task: Task,
    leadMinutes: number): Promise<void> {
    const event = this.makeEvent(task, leadMinutes);
    if (existing.title !== event.title || existing.type !== event.type || existing.isAllDay === true
      || existing.startTime !== event.startTime || existing.endTime !== event.endTime
      || existing.reminderTime?.length !== 1 || this.leadMinutes(existing) !== leadMinutes) {
      if (!this.hasPermission(WRITE_CALENDAR)) {
        throw new Error(PERMISSION_MESSAGE);
      }
      event.id = existing.id;
      await calendar.updateEvent(event);
    }
  }

  private async deleteEvents(calendar: calendarManager.Calendar, events: calendarManager.Event[]): Promise<void> {
    if (events.length > 0 && !this.hasPermission(WRITE_CALENDAR)) {
      throw new Error(PERMISSION_MESSAGE);
    }
    for (const event of events) {
      if (event.id !== undefined) {
        await calendar.deleteEvent(event.id);
      }
    }
  }

  private async syncEvents(calendar: calendarManager.Calendar, events: calendarManager.Event[], task: Task):
    Promise<boolean> {
    const leadMinutes = this.leadMinutes(events[0]);
    const completed = task.completedAt !== null && task.completedAt !== undefined;
    const expired = !completed && leadMinutes > 0 && !taskReminderIsFuture(task.deadline, leadMinutes, Date.now());
    if (completed || leadMinutes === 0 || expired) {
      await this.deleteEvents(calendar, events);
      await this.setKnownTask(task.id, false);
    } else {
      await this.updateIfChanged(calendar, events[0], task, leadMinutes);
      await this.deleteEvents(calendar, events.slice(1));
    }
    return expired;
  }
}
