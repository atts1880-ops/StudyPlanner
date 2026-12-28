import { common } from '@kit.AbilityKit';
import type { BusinessError } from '@kit.BasicServicesKit';
import { ActionButton, ChoiceButton, PickerField, PlannerField, SegmentedTabs, Ui, WeekSwitcher } from '../components/PlannerControls';
import { TodayView, FocusView, ReviewView } from '../components/WorkbenchViews';
import { TaskCountdownGrid, TaskColorPicker } from '../components/TaskCountdownViews';
import { CourseTimetable, CourseColorPicker } from '../components/CourseTimetable';
import { SCHOOL_PERIODS, groupCoursesByName } from '../logic/Timetable';
import type { CourseGroup } from '../logic/Timetable';
import { buildSemesterCourses, semesterWeek, SEMESTER_COURSE_SET, SEMESTER_WEEK_COUNT } from '../data/SemesterTimetable';
import { PlannerRepository, PlannerStateError } from '../data/PlannerRepository';
import { QwenSettings } from '../components/QwenSettings';
import { QwenPanel } from '../components/QwenPanel';
import type { TaskDraft } from '../data/QwenService';
import { TaskReminders } from '../data/TaskReminders';
import { currentMinute, DAY_MINUTES, formatDate, formatTime, MINUTE_MS, parseBeijing,
  startOfBeijingWeek, WEEK_MINUTES } from '../logic/BeijingTime';
import { buildRepeatedCourses, CourseRepeat } from '../logic/CourseRepeat';
import { comparePlanTimes, hasExpiredPlanPreview } from '../logic/PlanChanges';
import type { PlanTimeChange } from '../logic/PlanChanges';
import { buildPlanQuery, smartPreview } from '../logic/SmartPlan';
import type { PlanQuery } from '../logic/SmartPlan';
import { generatePlan } from '../logic/Scheduler';
import { DEFAULT_POMODORO_MINUTES } from '../logic/Workbench';
import type { FocusPlanState, FocusTimerSettings } from '../model/PlannerModels';
import { scheduledForWeek, placeTaskInFreeSlot, tasksForFreeSlot, unallocatedTasks, weekStudyWindows } from '../logic/FreeTime';
import type { ManualTaskOption } from '../logic/FreeTime';
import { parseDuration, validateRange, validateTaskSchedule } from '../logic/Validation';
import { Course, FocusSegment, PlanLockReason, PlanLockWarning, PlanResult, PlannerSnapshot, Priority, RecordKind,
  ScheduledTask, Task, TimeRange, TaskCategory, UnscheduledReason, UnscheduledTask } from '../model/PlannerModels';

enum Page { Today, Tasks, Week, Focus, Review, AiSettings }
const REMINDER_LEADS: number[] = [0, 60, 1440];
const TASK_PRIORITIES: Priority[] = [Priority.Low, Priority.Normal, Priority.High];
const REPEAT_PATTERNS: CourseRepeat[] = [CourseRepeat.Every, CourseRepeat.Odd, CourseRepeat.Even];
const PAGE_TITLES: string[] = ['今日概览', '学习任务', '周课表', '专注计时', '学习复盘', 'AI 配置'];
enum MenuDestination { Today, Tasks, Plan, Focus, Review, AiSettings }
interface MenuItem { label: string; destination: MenuDestination; icon: Resource; }
const STUDY_MENU: MenuItem[] = [
  { label: '今日概览', destination: MenuDestination.Today, icon: $r('app.media.ui_today') },
  { label: '学习任务', destination: MenuDestination.Tasks, icon: $r('app.media.ui_task') },
  { label: '周课表', destination: MenuDestination.Plan, icon: $r('app.media.ui_course') }
];
const FOCUS_MENU: MenuItem[] = [
  { label: '专注计时', destination: MenuDestination.Focus, icon: $r('app.media.ui_focus') },
  { label: '学习复盘', destination: MenuDestination.Review, icon: $r('app.media.ui_review') }
];

const SETTINGS_MENU: MenuItem[] = [
  { label: 'AI 配置', destination: MenuDestination.AiSettings, icon: $r('app.media.ui_lock') }
];

function emptySnapshot(): PlannerSnapshot {
  return { courses: [], tasks: [], archivedTasks: [], availability: [], inputRevision: 0,
    planRevision: -1, planGeneration: 0, plan: null, activeFocus: null, focusSegments: [] };
}

interface PlanView {
  plan: PlanResult;
  canLock: boolean;
}

function emptyPlan(): PlanResult {
  return { weekStart: 0, scheduled: [], unscheduled: [] };
}

function kindLabel(kind: RecordKind): string {
  if (kind === RecordKind.Course) {
    return '课程';
  }
  return kind === RecordKind.Task ? '任务' : '可学习时段';
}

function priorityLabel(priority: Priority): string {
  if (priority === Priority.High) {
    return '高';
  }
  return priority === Priority.Low ? '低' : '中';
}

function rangeLabel(start: number, end: number): string {
  const startDate = formatDate(start);
  const endDate = formatDate(end);
  return `${startDate}  ${formatTime(start)}–${startDate === endDate ? '' : `${endDate}  `}${formatTime(end)}`;
}

function lockReasonLabel(reason: PlanLockReason): string {
  switch (reason) {
    case PlanLockReason.TaskUnavailable: return '任务已完成或删除';
    case PlanLockReason.Past: return '时段已经开始或过去';
    case PlanLockReason.CourseConflict: return '与课程时间冲突';
    case PlanLockReason.OutsideAvailability: return '当前空闲时段无法容纳该任务';
    case PlanLockReason.AfterDeadline: return '时段超过任务截止时间';
    case PlanLockReason.RemainingChanged: return '剩余耗时或分段设置已变更';
  }
}

function unscheduledReasonLabel(reason: UnscheduledReason): string {
  switch (reason) {
    case UnscheduledReason.Overdue: return '截止时间已过';
    case UnscheduledReason.InsufficientTime: return '本周截止前的空闲时长不足';
    case UnscheduledReason.NoContinuousSlot: return '本周截止前缺少足够的连续空档';
  }
}

function planRangesLabel(ranges: TimeRange[]): string {
  return ranges.length > 0 ? ranges.map((range: TimeRange): string => rangeLabel(range.start, range.end)).join('\n') :
    '未安排';
}

@Styles function cardSurface() {
  .width('100%')
  .padding(Ui.pad)
  .backgroundColor($r('app.color.glass_surface'))
  .borderRadius(Ui.cardRadius)
  .border({ width: 1, color: $r('app.color.glass_border') })
  .shadow({ radius: 10, color: $r('app.color.shadow'), offsetY: 3 })
}

@Entry
@Component
struct Index {
  private repository: PlannerRepository | null = null;
  private reminders: TaskReminders | null = null;
  private reminderRead: number = 0;
  private clock: number = -1;
  private previewRevision: number = 0;
  private previewPlanGeneration: number = 0;
  private scroller: Scroller = new Scroller();
  @State drawerOpen: boolean = false;
  @State viewportHeight: number = 700;
  @State busy: boolean = false;
  @State ready: boolean = false;
  @State page: Page = Page.Today;
  @State openAi: boolean = false;
  @State nowMs: number = Date.now();
  @State snapshot: PlannerSnapshot = emptySnapshot();
  @State kind: RecordKind = RecordKind.Course;
  @State week: number = startOfBeijingWeek(currentMinute());
  @State preview: PlanResult = emptyPlan();
  @State previewChanges: PlanTimeChange[] = [];
  @State previewNewTasks: Task[] = [];
  @State previewReady: boolean = false;
  @State planEpoch: number = 0;
  @State previewSummary: string = '';
  @State completedList: boolean = false;
  @State detailId: number = 0;
  @State plannerOpen: boolean = false;
  @State showStudyList: boolean = false;
  @State notice: string = '';
  @State noticeError: boolean = false;

  @State courseRepeatOpen: boolean = false;
  @State courseRepeatFirst: string = '';
  @State courseRepeatLast: string = '';
  @State courseRepeatPattern: CourseRepeat = CourseRepeat.Every;
  @State courseRepeatError: string = '';
  @State taskScheduleExpanded: boolean = false;
  @State reminderLead: number = 0;
  @State reminderLoading: boolean = false;
  @State showCourseList: boolean = false;
  @State teacher: string = '';
  @State colorIndex: number = 0;
  @State focusTaskId: number = 0;
  @State focusSettings: FocusTimerSettings = { pomodoroMode: true, pomodoroMinutes: DEFAULT_POMODORO_MINUTES };
  @State focusPlans: FocusPlanState[] = [];
  @State manualOpen: boolean = false;
  @State manualSlot: TimeRange = { start: 0, end: 0 };
  @State manualTaskId: number = 0;
  @State manualError: string = '';
  @State editorOpen: boolean = false;
  @State editId: number = 0;
  @State name: string = '';
  @State location: string = '';
  @State date: string = '';
  @State startTime: string = '';
  @State endTime: string = '';
  @State duration: string = '';
  @State priority: Priority = Priority.Normal;
  @State allowSplit: boolean = false;
  @State remaining: string = '';
  @State remainingError: string = '';
  @State editingCompleted: boolean = false;
  private remainingEdited: boolean = false;
  @State category: TaskCategory = TaskCategory.Assignment;
  @State nameError: string = '';
  @State dateError: string = '';
  @State startError: string = '';
  @State endError: string = '';
  @State durationError: string = '';

  aboutToAppear(): void {
    this.initialize();
    this.startClock();
  }

  onBackPress(): boolean {
    if (this.drawerOpen) {
      this.drawerOpen = false;
      return true;
    }
    if (this.page === Page.AiSettings) {
      this.navigate(Page.Today);
      return true;
    }
    if (!this.editorOpen && !this.busy && this.page === Page.Tasks && this.detailId > 0) {
      this.detailId = 0;
      this.scroller.scrollEdge(Edge.Top);
      return true;
    }
    return false;
  }

  onPageShow(): void {
    this.startClock();
    if (this.ready && !this.busy) {
      this.reconcileTaskReminders(this.snapshot.tasks);
      if (this.detailId > 0) {
        this.loadTaskReminder(this.detailId);
      }
    }
  }

  onPageHide(): void {
    this.stopClock();
  }

  aboutToDisappear(): void {
    this.stopClock();
  }

  private startClock(): void {
    this.nowMs = Date.now();
    if (this.clock >= 0) {
      return;
    }
    this.clock = setInterval((): void => {
      const now = Date.now();
      const active = this.snapshot.activeFocus;
      if (this.page === Page.Today || (this.page === Page.Focus && active !== null && !active.paused) ||
        Math.floor(now / 60000) !== Math.floor(this.nowMs / 60000)) {
        this.nowMs = now;
      }
    }, 1000);
  }

  private stopClock(): void {
    if (this.clock >= 0) {
      clearInterval(this.clock);
      this.clock = -1;
    }
  }

  private async initialize(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.message('正在读取本地数据…');
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const repository = this.repository ?? await PlannerRepository.open(context);
      this.repository = repository;
      this.reminders = this.reminders ?? new TaskReminders(context);
      const semesterCourses = buildSemesterCourses();
      const added = await repository.importCoursesOnce(SEMESTER_COURSE_SET, semesterCourses);
      const snapshot = await repository.load();
      this.snapshot = snapshot;
      this.ready = true;
      this.message(added >= 0 ? `本学期课表已录入，新增 ${added} 次课程` : '');
      this.reconcileTaskReminders(snapshot.tasks);
    } catch (error) {
      this.message('无法读取本地数据，请重试。', true);
      console.error(`Planner initialization failed: ${(error as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private navigate(page: Page, openAi: boolean = false): void {
    this.openAi = openAi;
    this.drawerOpen = false;
    this.manualOpen = false;
    if (this.page !== page) {
      this.editorOpen = false;
      this.detailId = 0;
      this.plannerOpen = false;
      this.kind = page === Page.Tasks ? RecordKind.Task : RecordKind.Course;
      this.message('');
      this.page = page;
      this.nowMs = Date.now();
    }
    this.scroller.scrollEdge(Edge.Top);
  }

  private openTask(id: number): void {
    this.navigate(Page.Tasks);
    this.editorOpen = false;
    this.detailId = id;
    this.reminderLead = 0;
    this.loadTaskReminder(id);
  }

  private taskDetail(): Task[] {
    return this.snapshot.tasks.concat(this.snapshot.archivedTasks).filter((t: Task): boolean => t.id === this.detailId);
  }

  private openWeek(openAi: boolean = false, planner: boolean = false): void {
    this.navigate(Page.Week, openAi);
    this.plannerOpen = openAi || planner;
    const current = startOfBeijingWeek(currentMinute());
    if (this.week !== current) {
      this.week = current;
      this.clearPreview();
    }
  }

  private activeTask(id: number): boolean {
    return this.snapshot.activeFocus?.taskId === id;
  }

  private async reconcileTaskReminders(tasks: Task[]): Promise<void> {
    try {
      await this.reminders?.reconcile(tasks);
    } catch (error) {
      console.error(`Task reminder reconciliation failed: ${(error as Error).message}`);
    }
  }

  private async loadTaskReminder(taskId: number): Promise<void> {
    const reminders = this.reminders;
    const read = ++this.reminderRead;
    this.reminderLoading = false;
    if (reminders === null || !this.snapshot.tasks.some((task: Task): boolean =>
      task.id === taskId && task.completedAt == null)) {
      return;
    }
    this.reminderLoading = true;
    try {
      const lead = await reminders.load(taskId);
      if (read === this.reminderRead && taskId === this.detailId) {
        this.reminderLead = lead;
      }
    } catch (error) {
      if (read === this.reminderRead && taskId === this.detailId) {
        this.reminderLead = -1;
      }
      console.error(`Task reminder load failed: ${(error as Error).message}`);
    } finally {
      if (read === this.reminderRead) {
        this.reminderLoading = false;
      }
    }
  }

  private async setTaskReminder(task: Task, lead: number): Promise<void> {
    const reminders = this.reminders;
    if (reminders === null || this.busy || this.reminderLoading) {
      return;
    }
    this.busy = true;
    this.message('');
    try {
      await reminders.save(task, lead);
      this.reminderLead = lead;
      this.message(lead === 0 ? '到期提醒已关闭。' : '到期提醒已保存到系统日历。');
    } catch (error) {
      this.message((error as Error).message || '系统日历提醒设置失败，请重试。', true);
    } finally {
      this.busy = false;
    }
  }

  private async removeTaskReminder(taskId: number): Promise<string> {
    if (taskId <= 0 || this.reminders === null) {
      return '';
    }
    try {
      await this.reminders.remove(taskId);
      return '';
    } catch (error) {
      console.error(`Task reminder deletion failed: ${(error as Error).message}`);
      return '提醒未能取消，请在系统日历中检查。';
    }
  }

  private async updateData(operation: string, action: (r: PlannerRepository) => Promise<void>,
    success: string, removeReminderFor: number = 0): Promise<boolean> {
    const repository = this.repository;
    if (repository === null || !this.ready || this.busy) {
      return false;
    }
    this.busy = true;
    this.message('');
    try {
      await action(repository);
      const reminderWarning = await this.removeTaskReminder(removeReminderFor);
      try {
        const snapshot = await repository.load();
        if (this.previewReady && (this.previewRevision !== snapshot.inputRevision ||
          this.previewPlanGeneration !== snapshot.planGeneration)) {
          this.clearPreview();
        }
        this.snapshot = snapshot;
        this.nowMs = Date.now();
        this.message(reminderWarning === '' ? success : `${success} ${reminderWarning}`, reminderWarning !== '');
        return true;
      } catch (error) {
        this.ready = false;
        this.clearPreview();
        this.message('记录已保存，请重新加载本地数据。', true);
        return false;
      }
    } catch (error) {
      const failure = error as BusinessError;
      if (error instanceof PlannerStateError) {
        this.message(error.message, true);
      } else if (failure.code === 14800024) {
        this.message('本地数据库正忙，请稍后重试。', true);
      } else if (failure.code === 14800028 || failure.code === 14800021 ||
        failure.message?.startsWith('SQLite:') === true) {
        this.message('本地数据库操作失败。请重新打开学程后重试。', true);
      } else {
        this.message(operation + '失败，请重试。', true);
      }
      console.error(`Planner action failed (${operation}, code=${failure.code}): ${failure.message}`);
      return false;
    } finally {
      this.busy = false;
    }
  }

  private async markTaskCompleted(id: number): Promise<void> {
    const updated = await this.updateData('标记完成',
      (repository: PlannerRepository): Promise<void> => repository.completeTask(id, Date.now()), '任务已完成。', id);
    if (!updated) {
      return;
    }
    const completed = this.snapshot.tasks.some((task: Task): boolean => task.id === id && task.completedAt != null);
    if (!completed) {
      this.message('未能读回任务的完成状态，请重试。', true);
      return;
    }
    this.completedList = true;
    this.detailId = 0;
    this.scroller.scrollEdge(Edge.Top);
  }

  private prepareFocus(id: number): void {
    const active = this.snapshot.activeFocus;
    this.navigate(Page.Focus);
    if (active !== null) {
      if (active.taskId !== id) {
        this.message('请先结束当前专注，再切换任务。');
      }
      return;
    }
    this.focusTaskId = id;
  }

  private startFocus(id: number): void {
    const task = this.snapshot.tasks.find((item: Task): boolean => item.id === id);
    const minutes = Math.max(1, Math.min(1440, task?.remainingMinutes ?? task?.durationMinutes ?? DEFAULT_POMODORO_MINUTES));
    const settings: FocusTimerSettings = { pomodoroMode: this.focusSettings.pomodoroMode, pomodoroMinutes: minutes };
    this.focusSettings = settings;
    this.updateData('开始专注', (r: PlannerRepository): Promise<void> => r.startFocus(id, Date.now(), settings), '');
  }

  private async changeFocusTimer(settings: FocusTimerSettings): Promise<void> {
    const active = this.snapshot.activeFocus;
    if (active === null) {
      this.focusSettings = settings;
    } else if (active.paused &&
      await this.updateData('切换专注设置', (r: PlannerRepository): Promise<void> =>
        r.changeFocusTimer(active.id, settings, Date.now()), '')) {
      this.focusSettings = settings;
    }
  }

  private saveFocusPlan(plan: FocusPlanState): void {
    const kept = this.focusPlans.filter((item: FocusPlanState): boolean => item.taskId !== plan.taskId);
    kept.push(plan);
    this.focusPlans = kept;
  }

  private async settleFocus(id: number, remainingMinutes?: number): Promise<void> {
    const focus = this.snapshot.activeFocus;
    if (focus?.id !== id) {
      return;
    }
    this.focusTaskId = remainingMinutes === 0 ? 0 : focus.taskId;
    this.focusSettings = { pomodoroMode: focus.pomodoroMode, pomodoroMinutes: focus.pomodoroMinutes };
    const completed = remainingMinutes === 0;
    const saved = await this.updateData('结束专注',
      (r: PlannerRepository): Promise<void> => r.finishFocus(id, Date.now(), remainingMinutes),
      completed ? '太棒了！任务已完成，专注记录已保存。' : '专注已结束，进度与学习时长已保存。',
      completed ? focus.taskId : 0);
    if (saved && completed) {
      this.focusPlans = this.focusPlans.filter((item: FocusPlanState): boolean => item.taskId !== focus.taskId);
    }
  }

  private message(text: string, error: boolean = false): void {
    this.noticeError = error;
    if (!error && (text === '记录已保存。' || text === '记录已删除。' || text.startsWith('学习计划已保存') ||
      text === '每周学习目标已保存。' || text === '已锁定该时段。' || text === '已解锁该时段。' ||
      text.startsWith('专注已结束') || text.startsWith('太棒了！任务已完成') || text.startsWith('本学期课表已录入'))) {
      this.notice = '';
      try {
        this.getUIContext().getPromptAction().showToast({ message: text, duration: 2000 });
      } catch {
        this.notice = text;
      }
      return;
    }
    this.notice = text;
  }

  private clearFieldErrors(): void {
    this.nameError = '';
    this.dateError = '';
    this.startError = '';
    this.endError = '';
    this.durationError = '';
    this.remainingError = '';
  }

  private newRecord(openAi: boolean = false): void {
    this.openAi = openAi;
    this.editId = 0;
    this.courseRepeatOpen = false;
    this.courseRepeatError = '';
    this.taskScheduleExpanded = false;
    this.name = '';
    this.location = '';
    this.teacher = '';
    this.colorIndex = 0;
    const today = currentMinute();
    this.date = formatDate(this.kind === RecordKind.Task || startOfBeijingWeek(today) === this.week ? today : this.week);
    this.startTime = '';
    this.endTime = this.kind === RecordKind.Task ? '23:59' : '';
    this.duration = this.kind === RecordKind.Task ? '60' : '';
    this.priority = Priority.Normal;
    this.allowSplit = false;
    this.remaining = '';
    this.editingCompleted = false;
    this.remainingEdited = false;
    this.category = TaskCategory.Unclassified;
    this.clearFieldErrors();
    this.editorOpen = true;
    this.message('');
    this.scroller.scrollEdge(Edge.Top);
  }

  private createCourseAt(range: TimeRange): void {
    this.kind = RecordKind.Course;
    this.newRecord();
    this.date = formatDate(range.start);
    this.startTime = formatTime(range.start);
    this.endTime = formatTime(range.end);
  }

  private toggleCourseRepeat(): void {
    this.getUIContext().getFocusController().clearFocus();
    if (!this.courseRepeatOpen) {
      const selectedWeek = semesterWeek(startOfBeijingWeek(parseBeijing(this.date, '00:00')));
      this.courseRepeatFirst = `${selectedWeek || 1}`;
      this.courseRepeatLast = `${SEMESTER_WEEK_COUNT}`;
      this.courseRepeatPattern = CourseRepeat.Every;
    }
    this.courseRepeatError = '';
    this.courseRepeatOpen = !this.courseRepeatOpen;
  }

  private editCourse(item: Course): void {
    this.newRecord();
    this.editId = item.id;
    this.name = item.name;
    this.location = item.location;
    this.teacher = item.teacher ?? '';
    this.colorIndex = item.colorIndex ?? 0;
    this.date = formatDate(item.start);
    this.startTime = formatTime(item.start);
    this.endTime = formatTime(item.end);
  }

  private editTask(item: Task): void {
    this.newRecord();
    this.editId = item.id;
    this.name = item.name;
    this.date = formatDate(item.deadline);
    this.endTime = formatTime(item.deadline);
    this.duration = `${item.durationMinutes}`;
    this.priority = item.priority;
    this.allowSplit = item.allowSplit === true;
    this.editingCompleted = item.completedAt != null;
    this.remaining = String(item.remainingMinutes ?? item.durationMinutes);
    this.colorIndex = item.colorIndex ?? 0;
    this.category = item.category ?? TaskCategory.Unclassified;
  }

  private async saveRecord(): Promise<void> {
    const repository = this.repository;
    if (repository === null || this.busy || !this.ready) {
      return;
    }

    this.clearFieldErrors();
    const name = this.name.trim();
    if (this.kind !== RecordKind.Availability && name === '') {
      this.nameError = this.kind === RecordKind.Course ? '请输入课程名称。' : '请输入任务名称。';
    }

    this.busy = true;
    this.message('');
    let success = '记录已保存。';
    let reminderWarning = false;
    try {
      if (this.kind === RecordKind.Task) {
        const schedule = validateTaskSchedule(this.date, this.endTime, this.duration);
        this.dateError = schedule.dateError;
        this.endError = schedule.timeError;
        this.durationError = schedule.durationError;
        const remaining = this.remainingEdited ? parseDuration(this.remaining) : undefined;
        if (remaining !== undefined && Number.isNaN(remaining)) {
          this.remainingError = '请输入 1～1440 的整数。';
        }
        if (this.endError !== '' || this.durationError !== '' || this.remainingError !== '') {
          this.taskScheduleExpanded = true;
        }
        if (this.nameError !== '' || this.remainingError !== '' ||
          Number.isNaN(schedule.deadline) || Number.isNaN(schedule.durationMinutes)) {
          return;
        }
        const task: Task = { id: this.editId, name: name, deadline: schedule.deadline,
          durationMinutes: schedule.durationMinutes, priority: this.priority, category: this.category,
          colorIndex: this.colorIndex, allowSplit: this.allowSplit, remainingMinutes: remaining };
        await repository.saveTask(task);
        const previous = this.snapshot.tasks.find((item: Task): boolean => item.id === task.id);
        if (previous !== undefined && previous.completedAt == null && this.reminders !== null &&
          (previous.name !== task.name || previous.deadline !== task.deadline)) {
          try {
            if (await this.reminders.sync(task)) {
              success += '原提醒时间已过，提醒已关闭。';
            }
          } catch (error) {
            reminderWarning = true;
            success += '系统日历提醒更新失败，请检查提醒设置。';
            console.error(`Task reminder update failed: ${(error as Error).message}`);
          }
          this.loadTaskReminder(task.id);
        }
      } else {
        const checked = validateRange(this.date, this.startTime, this.endTime);
        this.dateError = checked.dateError;
        this.startError = checked.startError;
        this.endError = checked.endError;
        const range = checked.range;
        if (range === null || this.nameError !== '') {
          return;
        }
        if (this.kind === RecordKind.Course) {
          const course: Course = { id: this.editId, name: name, location: this.location.trim(),
            start: range.start, end: range.end, teacher: this.teacher.trim(), colorIndex: this.colorIndex };
          if (this.editId === 0 && this.courseRepeatOpen) {
            let courses: Course[];
            try {
              courses = buildRepeatedCourses(course, this.courseRepeatFirst, this.courseRepeatLast,
                this.courseRepeatPattern);
            } catch (error) {
              this.courseRepeatError = (error as Error).message;
              return;
            }
            const result = await repository.saveRepeatedCourses(courses);
            if (result.added === 0) {
              this.editorOpen = false;
              this.message(`所选的 ${result.skipped} 次课程均已存在。`);
              return;
            }
            success = `已添加 ${result.added} 次课程${result.skipped > 0 ? `，跳过 ${result.skipped} 次重复课程` : ''}。`;
            this.week = startOfBeijingWeek(courses[0].start);
            await this.refreshAfterEdit(repository, success);
            return;
          }
          await repository.saveCourse(course);
        } else {
          await repository.saveAvailability({ id: this.editId, start: range.start, end: range.end });
        }
      }
      if (this.kind === RecordKind.Task && this.editId === 0) {
        this.completedList = false;
      } else if (this.kind !== RecordKind.Task) {
        const newWeek = startOfBeijingWeek(parseBeijing(this.date, '00:00'));
        this.week = newWeek;
      }
      await this.refreshAfterEdit(repository, success, reminderWarning);
    } catch (error) {
      this.message('记录保存失败，请重试。', true);
      console.error(`Planner record save failed: ${(error as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private async refreshAfterEdit(repository: PlannerRepository, success: string, warning: boolean = false): Promise<void> {
    const hadPreview = this.previewReady;
    this.clearPreview();
    this.editorOpen = false;
    try {
      this.snapshot = await repository.load();
      this.message(hadPreview ? `${success} 原预览已失效，请重新生成计划。` : success, warning);
    } catch (error) {
      this.ready = false;
      this.message('变更已保存，刷新数据失败。请重新加载。', true);
      console.error(`Planner refresh failed: ${(error as Error).message}`);
    }
  }

  private askDelete(kind: RecordKind, id: number, name: string): void {
    this.getUIContext().showAlertDialog({
      title: `删除${kindLabel(kind)}？`,
      message: name,
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: { value: '删除', fontColor: $r('app.color.danger'), action: (): void => { this.deleteRecord(kind, id); } }
    });
  }

  private async deleteRecord(kind: RecordKind, id: number): Promise<void> {
    const repository = this.repository;
    if (repository === null || this.busy || !this.ready) {
      return;
    }
    this.busy = true;
    try {
      await repository.deleteRecord(kind, id);
      const warning = kind === RecordKind.Task ? await this.removeTaskReminder(id) : '';
      this.detailId = 0;
      await this.refreshAfterEdit(repository, warning === '' ? '记录已删除。' : `记录已删除。${warning}`, warning !== '');
    } catch (error) {
      this.message('记录删除失败，请重试。', true);
      console.error(`Planner record delete failed: ${(error as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private moveWeek(weeks: number): void {
    this.week += weeks * WEEK_MINUTES;
    this.manualOpen = false;
    this.editorOpen = false;
    this.clearPreview();
    this.message('');
  }

  private clearPreview(): void {
    this.previewReady = false;
    this.previewNewTasks = [];
  }

  private makePreview(): void {
    this.planEpoch++;
    const plan = generatePlan(this.snapshot.courses, this.snapshot.tasks, weekStudyWindows(this.week), this.week,
      Date.now(), this.snapshot.plan);
    this.showPreview(plan, '');
  }

  private receivePlan(query: PlanQuery, response: string): void {
    if (this.busy || !this.ready || this.page !== Page.Week || !this.plannerOpen || this.editorOpen || this.manualOpen) {
      throw new Error('当前计划状态已变化，请重新排程。');
    }
    const preview = smartPreview(this.snapshot, this.week, Date.now(), query, response);
    this.showPreview(preview.plan, preview.summary, preview.newTasks);
  }

  private showPreview(plan: PlanResult, summary: string, newTasks: Task[] = []): void {
    this.preview = plan;
    this.previewSummary = summary;
    this.previewNewTasks = newTasks;
    this.previewChanges = comparePlanTimes(this.snapshot.plan, plan);
    this.previewRevision = this.snapshot.inputRevision;
    this.previewPlanGeneration = this.snapshot.planGeneration;
    this.plannerOpen = false;
    this.showStudyList = true;
    this.previewReady = true;
    this.message('');
  }

  private canLockPlanItem(item: ScheduledTask): boolean {
    return item.locked === true || (item.start >= Math.ceil(this.nowMs / MINUTE_MS) &&
      this.snapshot.tasks.some((task: Task): boolean => task.id === item.taskId && task.completedAt == null));
  }

  private async togglePlanLock(item: ScheduledTask): Promise<void> {
    const repository = this.repository;
    if (repository === null || this.busy || !this.ready) {
      return;
    }
    const lock = item.locked !== true;
    if (lock && item.start < Math.ceil(Date.now() / MINUTE_MS)) {
      this.message('该时段已开始，请选择未来时段。', true);
      return;
    }
    this.busy = true;
    this.message('');
    try {
      const saved = await repository.setPlanItemLocked(this.week, item.taskId, item.start, item.end, lock,
        this.snapshot.inputRevision);
      const success = lock ? '已锁定该时段。' : '已解锁该时段。';
      await this.refreshAfterEdit(repository, saved ? success : '计划已变化，请重试。', !saved);
    } catch (error) {
      this.message('更新时段锁定失败，请重试。', true);
      console.error(`Planner plan lock failed: ${(error as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private async confirmPlan(): Promise<void> {
    const repository = this.repository;
    if (repository === null || this.busy || !this.ready) {
      return;
    }
    if (!this.previewReady) {
      this.message('请先生成一份新的预览。', true);
      return;
    }
    if (hasExpiredPlanPreview(this.preview, this.snapshot.tasks.concat(this.previewNewTasks), Date.now())) {
      if (this.previewSummary) {
        this.clearPreview();
        this.message('预览中的时段已过，请重新生成 AI 或本地预览。', true);
      } else {
        this.makePreview();
        this.message('时间已变化，已重新排程。请查看新预览后确认。', true);
      }
      return;
    }
    this.busy = true;
    const addedCount = this.previewNewTasks.length;
    try {
      if (await repository.savePlan(this.preview, this.previewRevision, this.previewPlanGeneration, true,
        this.previewNewTasks)) {
        this.clearPreview();
        await this.refreshAfterEdit(repository, addedCount > 0 ?
          `学习计划已保存，并新增 ${addedCount} 项学习任务。` : '学习计划已保存。');
      } else {
        await this.refreshAfterEdit(repository, '计划或录入数据已更新，请重新预览。', true);
      }
    } catch (error) {
      this.message('计划保存失败，请重试。', true);
      console.error(`Planner plan save failed: ${(error as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private weekCourses(): Course[] {
    return this.snapshot.courses.filter((c: Course): boolean => c.start < this.week + WEEK_MINUTES && c.end > this.week);
  }

  private weekCourseGroups(): CourseGroup[] {
    return groupCoursesByName(this.weekCourses());
  }

  private courseGroupKey(group: CourseGroup): string {
    return group.name + '/' + group.courses.map((course: Course): string =>
      `${course.id}/${course.start}/${course.end}/${course.teacher}/${course.location}/${course.colorIndex}`).join('|');
  }

  private gridSchedule(): ScheduledTask[] {
    return scheduledForWeek(this.snapshot, this.week, this.previewReady ? this.preview : this.snapshot.plan,
      this.previewReady ? this.previewNewTasks : []);
  }

  private chooseFreeHour(slot: TimeRange, period: TimeRange): void {
    if (this.previewReady) {
      this.getUIContext().showAlertDialog({
        title: '正在预览周计划', message: '请先确认保存或取消预览，再手动安排这个时段。',
        confirm: { value: '知道了', action: (): void => {} }
      });
      return;
    }
    this.getUIContext().showAlertDialog({
      title: this.dayLabel(slot.start) + '  ' + formatTime(slot.start) + '–' + formatTime(slot.end),
      message: '选择任务或按节次加课。',
      primaryButton: { value: '新增课程', action: (): void => this.createCourseAt(period) },
      secondaryButton: { value: '安排任务', action: (): void => this.openManualSlot(slot) }
    });
  }

  private inspectStudy(item: ScheduledTask): void {
    const detail = this.dayLabel(item.start) + '  ' + formatTime(item.start) + '–' + formatTime(item.end) +
      (item.locked ? ' · 已锁定' : '');
    if (this.previewReady || !this.canLockPlanItem(item)) {
      this.getUIContext().showAlertDialog({
        title: item.name, message: detail + (this.previewReady ? '\n预览中，保存后可管理时段。' : ''),
        confirm: { value: '关闭', action: (): void => {} }
      });
      return;
    }
    this.getUIContext().showAlertDialog({
      title: item.name, message: detail,
      buttons: [
        { value: item.locked ? '解锁' : '锁定', action: (): void => { this.togglePlanLock(item); } },
        { value: '移出', fontColor: $r('app.color.danger'), action: (): void => this.askRemoveAllocation(item) },
        { value: '关闭', action: (): void => {} }
      ]
    });
  }

  private openManualSlot(slot: TimeRange): void {
    this.nowMs = Date.now();
    this.manualSlot = slot;
    this.manualTaskId = 0;
    this.manualError = '';
    this.manualOpen = true;
    this.message('');
  }

  private manualOptions(): ManualTaskOption[] {
    return tasksForFreeSlot(this.snapshot, this.week, this.manualSlot, this.nowMs);
  }

  private manualTaskName(): string {
    const selected = this.manualOptions().find((item: ManualTaskOption): boolean => item.task.id === this.manualTaskId);
    return selected === undefined ? '选择待安排任务' : selected.task.name + ' · ' + selected.minutes + ' 分钟';
  }

  private manualEnd(): string {
    const selected = this.manualOptions().find((item: ManualTaskOption): boolean => item.task.id === this.manualTaskId);
    return selected === undefined ? '' : formatTime(this.manualSlot.start + selected.minutes);
  }

  private async saveManualPlacement(replaceOtherWeek: boolean = false): Promise<void> {
    if (this.repository === null || this.busy || !this.ready || !this.manualOpen) {
      return;
    }
    if (this.manualTaskId === 0) {
      this.manualError = '请选择一项任务。';
      return;
    }
    let plan: PlanResult;
    try {
      plan = placeTaskInFreeSlot(this.snapshot, this.week, this.manualSlot, this.manualTaskId, Date.now());
    } catch (error) {
      this.manualError = (error as Error).message;
      return;
    }
    const savedWeek = this.snapshot.plan?.weekStart;
    if (savedWeek !== undefined && savedWeek !== this.week && !replaceOtherWeek) {
      this.getUIContext().showAlertDialog({
        title: '替换当前保存的周计划？',
        message: '学程当前保留一份周计划。确认后会用所选周的安排替换 ' + formatDate(savedWeek) + ' 当周的计划。',
        primaryButton: { value: '取消', action: (): void => {} },
        secondaryButton: { value: '替换并安排', action: (): void => { this.saveManualPlacement(true); } }
      });
      return;
    }
    await this.persistManualChange(plan, '已安排到周计划。');
  }

  private askRemoveAllocation(item: ScheduledTask): void {
    this.getUIContext().showAlertDialog({
      title: '移出这段安排？', message: item.name + ' · ' + rangeLabel(item.start, item.end),
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: { value: '移出', action: (): void => { this.removeAllocation(item); } }
    });
  }

  private async removeAllocation(item: ScheduledTask): Promise<void> {
    const plan = this.snapshot.plan;
    if (plan === null || plan.weekStart !== this.week) {
      return;
    }
    const kept = plan.scheduled.filter((segment: ScheduledTask): boolean =>
      segment.taskId !== item.taskId || segment.start !== item.start || segment.end !== item.end);
    if (kept.length === plan.scheduled.length) {
      return;
    }
    await this.persistManualChange({ weekStart: plan.weekStart, scheduled: kept,
      unscheduled: plan.unscheduled.filter((entry: UnscheduledTask): boolean => entry.taskId !== item.taskId) },
      '已移出这段安排，可以点空闲圆圈重新选择。');
  }

  private async persistManualChange(plan: PlanResult, success: string): Promise<void> {
    const repository = this.repository;
    if (repository === null || this.busy || !this.ready) {
      return;
    }
    this.busy = true;
    this.manualError = '';
    try {
      const saved = await repository.savePlan(plan, this.snapshot.inputRevision, this.snapshot.planGeneration, false);
      if (saved) {
        this.manualOpen = false;
        await this.refreshAfterEdit(repository, success);
      } else {
        this.clearPreview();
        this.snapshot = await repository.load();
        const failure = '课程或计划已变更，请重新选择时段。';
        if (this.manualOpen) {
          this.manualError = failure;
        } else {
          this.message(failure, true);
        }
      }
    } catch (error) {
      const failure = '安排保存失败，请重试。';
      if (this.manualOpen) {
        this.manualError = failure;
      } else {
        this.message(failure, true);
      }
      console.error('Manual plan change failed: ' + (error as Error).message);
    } finally {
      this.busy = false;
    }
  }

  private pendingInPlan(plan: PlanResult): ManualTaskOption[] {
    return unallocatedTasks(this.snapshot, plan.weekStart, this.nowMs)
      .filter((option: ManualTaskOption): boolean => !plan.unscheduled.some((item: UnscheduledTask): boolean =>
        item.taskId === option.task.id));
  }

  private visibleTasks(): Task[] {
    return this.snapshot.tasks.filter((item: Task): boolean => (item.completedAt != null) === this.completedList);
  }

  private taskKey(item: Task): string {
    return `${item.id}/${item.name}/${item.deadline}/${item.durationMinutes}/${item.remainingMinutes}/` +
      `${item.priority}/${item.category}/${item.completedAt}/${this.activeTask(item.id)}`;
  }

  @Builder
  private header() {
    Row() {
      Row({ space: 6 }) {
        if (this.page === Page.Tasks && this.detailId > 0) {
          ActionButton({ icon: $r('app.media.ui_next'), angle: 180, hint: '返回任务列表', locked: this.busy,
            onTap: (): void => { this.detailId = 0; this.scroller.scrollEdge(Edge.Top); } })
        } else {
          ActionButton({ icon: $r('app.media.ui_menu'), hint: '打开功能菜单', locked: this.busy,
            onTap: (): void => { this.drawerOpen = true; } })
        }
        Text(this.pageTitle()).fontSize(20).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink')).layoutWeight(1)
        if (this.page === Page.Tasks && this.detailId === 0) {
          ActionButton({ label: '添加', hint: '添加学习任务', showIcon: true, primary: true,
            locked: this.busy || !this.ready, onTap: (): void => this.newRecord() })
        } else if (this.page === Page.Week) {
          ActionButton({ label: '加课', showIcon: true, primary: true, hint: '新增课程',
            locked: this.busy || !this.ready,
            onTap: (): void => this.createCourseAt({ start: this.week + 8 * 60, end: this.week + 9 * 60 + 45 }) })
        } else if (this.page === Page.Today) {
          Text('学程').fontSize(Ui.body).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
        }
      }.width('100%').constraintSize({ maxWidth: Ui.contentWidth })
        .padding({ top: 8, bottom: 8, left: 8, right: Ui.pad })
    }.width('100%').justifyContent(FlexAlign.Center)
      .border({ width: { bottom: 1 }, color: $r('app.color.line') })
      .backgroundColor($r('app.color.glass_surface')).backdropBlur(14)
  }

  private menuDestination(): MenuDestination {
    if (this.page === Page.Today) {
      return MenuDestination.Today;
    }
    if (this.page === Page.Tasks) {
      return MenuDestination.Tasks;
    }
    if (this.page === Page.Focus) {
      return MenuDestination.Focus;
    }
    if (this.page === Page.Review) {
      return MenuDestination.Review;
    }
    if (this.page === Page.AiSettings) {
      return MenuDestination.AiSettings;
    }
    return MenuDestination.Plan;
  }

  private selectMenu(destination: MenuDestination): void {
    this.editorOpen = false;
    if (destination === MenuDestination.Today) {
      this.navigate(Page.Today);
    } else if (destination === MenuDestination.Tasks) {
      this.navigate(Page.Tasks);
      this.kind = RecordKind.Task;
      this.detailId = 0;
    } else if (destination === MenuDestination.Focus) {
      this.navigate(Page.Focus);
    } else if (destination === MenuDestination.Review) {
      this.navigate(Page.Review);
    } else if (destination === MenuDestination.AiSettings) {
      this.navigate(Page.AiSettings);
    } else {
      this.navigate(Page.Week);
      this.kind = RecordKind.Course;
    }
  }

  private pageTitle(): string {
    if (this.page === Page.Tasks && this.detailId > 0) {
      return '任务详情';
    }
    return PAGE_TITLES[this.page];
  }

  @Builder
  private menuGroup(items: MenuItem[]) {
    ForEach(items, (item: MenuItem) => {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 12 }) {
          Image(item.icon).width(21).height(21).accessibilityLevel('no')
            .fillColor(this.menuDestination() === item.destination ?
              $r('app.color.sidebar_accent') : $r('app.color.sidebar_muted'))
          Text(item.label).fontSize(16)
            .fontWeight(this.menuDestination() === item.destination ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(this.menuDestination() === item.destination ?
              $r('app.color.sidebar_accent') : $r('app.color.sidebar_ink'))
            .layoutWeight(1).textAlign(TextAlign.Start)
          if (this.menuDestination() === item.destination) {
            Row().width(6).height(6).borderRadius(3).backgroundColor($r('app.color.sidebar_accent'))
          }
        }.width('100%').padding({ left: 12, right: 14, top: 14, bottom: 14 })
      }.width('100%').padding(0).constraintSize({ minHeight: 48 }).borderRadius(Ui.controlRadius)
        .backgroundColor(this.menuDestination() === item.destination ?
          $r('app.color.sidebar_selected') : $r('app.color.sidebar_surface'))
        .accessibilityText(item.label + (this.menuDestination() === item.destination ? '，当前页面' : ''))
        .enabled(!this.busy).onClick((): void => this.selectMenu(item.destination))
    }, (item: MenuItem): string => String(item.destination))
  }

  @Builder
  private drawer() {
    Row() {
      Column({ space: 16 }) {
        Row({ space: 8 }) {
          Column({ space: 4 }) {
            Text('学程').fontSize(24).fontWeight(FontWeight.Bold).fontColor($r('app.color.sidebar_ink'))
            Text('个人学习与日程规划').fontSize(12).fontColor($r('app.color.sidebar_muted'))
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Button({ type: ButtonType.Normal }) {
            Image($r('app.media.ui_close')).width(24).height(24)
              .fillColor($r('app.color.sidebar_ink')).accessibilityLevel('no')
          }.width(Ui.touch).height(Ui.touch).padding(0).borderRadius(Ui.controlRadius)
            .backgroundColor($r('app.color.sidebar_selected'))
            .accessibilityText('关闭功能菜单').onClick((): void => { this.drawerOpen = false; })
        }.width('100%')
        Divider().color($r('app.color.sidebar_line'))
        Scroll() {
          Column({ space: 6 }) {
            Text('学习工作台').fontSize(13).fontColor($r('app.color.sidebar_muted')).padding({ top: 4, bottom: 8, left: 12 })
            this.menuGroup(STUDY_MENU)
            Text('专注与复盘').fontSize(13).fontColor($r('app.color.sidebar_muted')).padding({ top: 20, bottom: 8, left: 12 })
            this.menuGroup(FOCUS_MENU)
            Text('设置').fontSize(13).fontColor($r('app.color.sidebar_muted')).padding({ top: 20, bottom: 8, left: 12 })
            this.menuGroup(SETTINGS_MENU)
          }.width('100%').alignItems(HorizontalAlign.Start)
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).align(Alignment.Top)
      }.width('82%').constraintSize({ maxWidth: 320 }).height('100%').padding(Ui.pad)
        .borderRadius({ topRight: Ui.cardRadius, bottomRight: Ui.cardRadius })
        .backgroundColor($r('app.color.sidebar_surface'))
      Blank().layoutWeight(1).height('100%').accessibilityText('关闭功能菜单')
        .onClick((): void => { this.drawerOpen = false; })
    }.width('100%').height('100%').alignItems(VerticalAlign.Top)
  }

  @Builder
  private taskReminderControls(item: Task) {
    Column({ space: 8 }) {
      Text('系统日历提醒').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      if (this.reminderLoading || this.reminderLead < 0) {
        Text(this.reminderLoading ? '正在读取提醒…' : '暂时无法读取系统日历提醒。')
          .fontSize(Ui.caption).fontColor($r('app.color.muted'))
      }
      SegmentedTabs({ labels: ['关闭', '提前1小时', '提前1天'], compact: true,
        selectedIndex: this.reminderLoading ? -1 : REMINDER_LEADS.indexOf(this.reminderLead),
        locked: this.busy || this.reminderLoading,
        onSelect: (index: number): void => { this.setTaskReminder(item, REMINDER_LEADS[index]); } })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private taskCard(item: Task, archived: boolean) {
    Column({ space: 7 }) {
      Text(item.name).fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      Text(`${formatDate(item.deadline)} ${formatTime(item.deadline)} 截止 · 优先级 ${priorityLabel(item.priority)}`)
        .fontSize(14).fontColor($r('app.color.muted'))
      Text(item.completedAt != null ? `预计 ${item.durationMinutes} 分钟` :
        `预计 ${item.durationMinutes} 分钟 · 剩余 ${item.remainingMinutes ?? item.durationMinutes} 分钟`)
        .fontSize(14).fontColor($r('app.color.muted'))
      if (item.completedAt != null) {
        Text(`完成于 ${formatDate(Math.floor(Number(item.completedAt) / 60000))} ${formatTime(Math.floor(Number(item.completedAt) / 60000))}`)
          .fontSize(14).fontColor($r('app.color.accent'))
      }
      if (archived) {
        Text('已从任务列表删除').fontSize(14).fontColor($r('app.color.muted'))
      } else if (this.activeTask(item.id)) {
        ChoiceButton({ label: '返回当前专注', primary: true, locked: this.busy,
          onTap: (): void => this.navigate(Page.Focus) })
      } else {
        if (item.completedAt == null) {
          Row({ space: 8 }) {
            Column() {
              ChoiceButton({ label: '去专注', primary: true, locked: this.busy,
                onTap: (): void => this.prepareFocus(item.id) })
            }.layoutWeight(1)
            Column() {
              ChoiceButton({ label: '标记完成', locked: this.busy,
                onTap: (): void => {
                  this.getUIContext().showAlertDialog({
                    title: '标记为已完成？', message: item.name,
                    primaryButton: { value: '取消', action: (): void => {} },
                    secondaryButton: { value: '完成', action: (): void => { this.markTaskCompleted(item.id); } }
                  });
                } })
            }.layoutWeight(1)
          }.width('100%')
        }
        Row() {
          Blank()
          this.recordActions(item.name, (): void => this.editTask(item), (): void => this.askDelete(RecordKind.Task, item.id, item.name))
        }.width('100%')
      }
      if (!archived && item.completedAt == null) {
        Divider().color($r('app.color.line')).margin({ top: 6, bottom: 6 })
        this.taskReminderControls(item)
      }
    }.alignItems(HorizontalAlign.Start).cardSurface()
  }

  @Builder
  private tasksPage() {
    Column({ space: 12 }) {
      if (this.detailId > 0) {
        ForEach(this.taskDetail(), (item: Task) => {
          this.taskCard(item, this.snapshot.archivedTasks.some((t: Task): boolean => t.id === item.id))
        }, (item: Task): string => this.taskKey(item))
      } else {
        SegmentedTabs({ labels: ['待完成', '已完成'], selectedIndex: this.completedList ? 1 : 0,
          locked: this.busy, onSelect: (index: number): void => { this.completedList = index === 1; } })
        if (this.visibleTasks().length === 0) {
          if (this.completedList) {
            this.empty('还没有已完成任务', '标记完成后可以在这里查看。')
          } else {
            this.empty('没有待完成任务', '添加一项作业或复习任务，开始安排学习。')
          }
        }
        TaskCountdownGrid({ tasks: this.visibleTasks(), nowMs: this.nowMs, busy: this.busy,
          onOpen: (id: number): void => this.openTask(id) })
      }
    }.width('100%')
  }

  @Builder
  private courseList() {
    Row({ space: 6 }) {
      Text('本周 ' + this.weekCourseGroups().length + ' 门 · ' + this.weekCourses().length + ' 次' +
        '  /  共 ' + this.snapshot.courses.length + ' 次').fontSize(Ui.caption)
        .fontColor($r('app.color.muted')).layoutWeight(1)
      ActionButton({ label: this.showCourseList ? '收起列表' : '课程列表', showIcon: true,
        icon: $r('app.media.ui_next'), angle: this.showCourseList ? -90 : 90, locked: this.busy,
        onTap: (): void => { this.showCourseList = !this.showCourseList; } })
    }.width('100%')
    if (this.showCourseList) {
      ForEach(this.weekCourseGroups(), (group: CourseGroup) => {
        this.courseGroupCard(group)
      }, (group: CourseGroup): string => this.courseGroupKey(group))
    }
  }

  @Builder
  private manualSheet() {
    Column() {
      Row() {
        Text('安排任务').fontSize(Ui.title).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).layoutWeight(1)
        ActionButton({ icon: $r('app.media.ui_close'), hint: '关闭安排', locked: this.busy,
          onTap: (): void => { this.manualOpen = false; } })
      }.width('100%').padding({ left: Ui.pad, right: 8, top: 6, bottom: 6 })
      Divider().color($r('app.color.line'))
      Scroll() {
        Column({ space: Ui.gap }) {
          Text(this.dayLabel(this.manualSlot.start) + '  ' +
            formatTime(this.manualSlot.start) + '–' + formatTime(this.manualSlot.end))
            .fontSize(Ui.body).fontColor($r('app.color.accent')).fontWeight(FontWeight.Medium)
          if (this.manualOptions().length === 0) {
            Text('这一个小时没有合适的待安排任务。超过 60 分钟的任务可以使用自动排程。')
              .fontSize(Ui.body).fontColor($r('app.color.muted'))
          } else {
            Select(this.manualOptions().map((option: ManualTaskOption): SelectOption =>
              ({ value: option.task.name + ' · ' + option.minutes + ' 分钟' })))
              .value(this.manualTaskName()).font({ size: 14 }).fontColor($r('app.color.ink'))
              .backgroundColor($r('app.color.field')).borderRadius(Ui.controlRadius)
              .width('100%').height(48).enabled(!this.busy)
              .accessibilityText('选择要安排的任务')
              .onSelect((index: number): void => {
                const selected = this.manualOptions()[index];
                if (selected !== undefined) {
                  this.manualTaskId = selected.task.id;
                  this.manualError = '';
                }
              })
            if (this.manualEnd() !== '') {
              Text('预计于 ' + this.manualEnd() + ' 结束 · 保存后锁定此时段')
                .fontSize(Ui.caption).fontColor($r('app.color.muted'))
            }
          }
          if (this.manualError !== '') {
            Text(this.manualError).fontSize(Ui.caption).fontColor($r('app.color.danger'))
          }
        }.width('100%').padding(Ui.pad).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
      Divider().color($r('app.color.line'))
      Row({ space: 8 }) {
        Blank()
        ActionButton({ label: '取消', subdued: true, locked: this.busy, onTap: (): void => { this.manualOpen = false; } })
        ActionButton({ label: this.busy ? '保存中…' : '确认安排', primary: true,
          locked: this.busy || this.manualTaskId === 0 || this.manualOptions().length === 0,
          onTap: (): void => { this.saveManualPlacement(); } })
      }.width('100%').padding(Ui.pad)
    }.height('100%').width('100%').constraintSize({ maxWidth: 640 }).backgroundColor($r('app.color.surface'))
  }

  private dayLabel(start: number): string {
    const day = Math.floor((start - startOfBeijingWeek(start)) / DAY_MINUTES);
    return '周' + '一二三四五六日'.charAt(day) + '  ' + formatDate(start).slice(5);
  }

  @Builder
  private courseGroupCard(group: CourseGroup) {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(group.name).fontSize(17).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).layoutWeight(1)
        Text(group.courses.length + '次').fontSize(12).fontColor($r('app.color.muted')).flexShrink(0)
      }.width('100%').alignItems(VerticalAlign.Top)
      ForEach(group.courses, (item: Course) => {
        Row({ space: 8 }) {
          Column({ space: 5 }) {
            Text(formatDate(item.start)).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
            Text(formatTime(item.start) + '–' + (formatDate(item.start) === formatDate(item.end) ? '' :
              formatDate(item.end) + ' ') + formatTime(item.end)).fontSize(13).fontColor($r('app.color.accent'))
            if ((item.teacher ?? '') !== '' || item.location !== '') {
              Text([item.teacher ?? '', item.location].filter((text: string): boolean => text !== '').join(' · '))
                .fontSize(12).fontColor($r('app.color.muted'))
            }
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          this.recordActions(group.name + rangeLabel(item.start, item.end), (): void => this.editCourse(item),
            (): void => this.askDelete(RecordKind.Course, item.id, item.name + '\n' + rangeLabel(item.start, item.end)))
        }.width('100%').padding({ top: 6, bottom: 6 }).alignItems(VerticalAlign.Center)
      }, (item: Course): string => String(item.id))
    }.alignItems(HorizontalAlign.Start).cardSurface()
  }

  private chooseDate(): void {
    this.getUIContext().getFocusController().clearFocus();
    const fallback = formatDate(currentMinute());
    const date = Number.isNaN(parseBeijing(this.date, '00:00')) ? fallback : this.date.trim();
    this.getUIContext().showDatePickerDialog({
      start: new Date(1970, 0, 1), end: new Date(2100, 11, 31),
      selected: new Date(Number(date.substring(0, 4)), Number(date.substring(5, 7)) - 1, Number(date.substring(8, 10))),
      onDateAccept: (value: Date): void => {
        this.date = value.getFullYear() + '-' + ('0' + (value.getMonth() + 1)).slice(-2) + '-' +
          ('0' + value.getDate()).slice(-2);
        this.dateError = '';
      }
    });
  }

  private choosePriority(level: Priority): void {
    this.getUIContext().getFocusController().clearFocus();
    this.priority = level;
  }

  private fillTask(draft: TaskDraft): void {
    if (!this.editorOpen || this.editId !== 0 || this.kind !== RecordKind.Task || this.busy) {
      return;
    }
    this.clearFieldErrors();
    this.name = draft.name;
    this.date = draft.date;
    this.endTime = draft.time;
    this.updateTaskDuration(String(draft.minutes));
    this.priority = draft.priority;
    this.taskScheduleExpanded = true;
    this.message('');
  }

  private updateTaskDuration(value: string): void {
    const previous = this.duration;
    this.duration = value;
    this.durationError = '';
    if (this.editId > 0 && !this.editingCompleted && !this.remainingEdited && this.remaining === previous &&
      !this.snapshot.focusSegments.some((segment: FocusSegment): boolean => segment.taskId === this.editId)) {
      this.remaining = value;
      this.remainingError = '';
    }
  }

  @Builder
  private taskScheduleSettings() {
    Column({ space: 10 }) {
      ActionButton({ label: this.taskScheduleExpanded ? '收起排程设置' : '排程设置', showIcon: true,
        icon: $r('app.media.ui_next'), angle: this.taskScheduleExpanded ? -90 : 90, locked: this.busy,
        onTap: (): void => {
          this.getUIContext().getFocusController().clearFocus();
          this.taskScheduleExpanded = !this.taskScheduleExpanded;
        } })
      if (this.taskScheduleExpanded) {
        Row({ space: Ui.gap }) {
          Column() {
            this.timeField(false)
          }.layoutWeight(1)
          Column() {
            PlannerField({ label: '预计耗时（分钟）', value: this.duration, hint: '1～1440', error: this.durationError,
              numeric: true, locked: this.busy,
              onValueChange: (value: string): void => this.updateTaskDuration(value) })
          }.layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top)
        if (this.editId > 0 && !this.editingCompleted) {
          PlannerField({ label: '剩余耗时（分钟）', value: this.remaining, hint: '1～1440',
            error: this.remainingError, numeric: true, locked: this.busy,
            onValueChange: (value: string): void => {
              this.remaining = value;
              this.remainingEdited = true;
              this.remainingError = '';
            } })
        }
        Text('优先级').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        SegmentedTabs({ labels: ['低', '普通', '高'], selectedIndex: TASK_PRIORITIES.indexOf(this.priority),
          locked: this.busy, onSelect: (index: number): void => this.choosePriority(TASK_PRIORITIES[index]) })
        Row({ space: 8 }) {
          Column({ space: 4 }) {
            Text('允许分段排程').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
            Text('连续空档不足时，可分到多个时段。').fontSize(12).fontColor($r('app.color.muted'))
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.allowSplit }).selectedColor($r('app.color.accent')).enabled(!this.busy)
            .accessibilityText('允许分段排程').onChange((value: boolean): void => { this.allowSplit = value; })
        }.width('100%').alignItems(VerticalAlign.Center)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  private chooseTime(start: boolean): void {
    this.getUIContext().getFocusController().clearFocus();
    const value = start ? this.startTime : this.endTime;
    const date = Number.isNaN(parseBeijing(this.date, '00:00')) ? formatDate(currentMinute()) : this.date.trim();
    const time = Number.isNaN(parseBeijing(date, value)) ? (start ? '19:00' : '21:00') : value.trim();
    const selected = new Date(Number(date.slice(0, 4)), Number(date.slice(5, 7)) - 1, Number(date.slice(8, 10)));
    selected.setHours(Number(time.slice(0, 2)), Number(time.slice(3)), 0, 0);
    this.getUIContext().showTimePickerDialog({
      selected: selected, useMilitaryTime: true,
      onAccept: (result: TimePickerResult): void => {
        const text = ('0' + (result.hour ?? selected.getHours())).slice(-2) + ':' +
          ('0' + (result.minute ?? selected.getMinutes())).slice(-2);
        if (start) {
          this.startTime = text;
          this.startError = '';
        } else {
          this.endTime = text;
          this.endError = '';
        }
      }
    });
  }

  @Builder
  private timeField(start: boolean) {
    PickerField({ label: start ? '开始时间' : this.kind === RecordKind.Task ? '截止时间' : '结束时间',
      value: start ? this.startTime : this.endTime, hint: 'HH:mm', error: start ? this.startError : this.endError,
      locked: this.busy, icon: $r('app.media.ui_clock'), onPick: (): void => this.chooseTime(start),
      onValueChange: (value: string): void => {
        if (start) {
          this.startTime = value;
          this.startError = '';
        } else {
          this.endTime = value;
          this.endError = '';
        }
      } })
  }

  @Builder
  private editorSheet() {
    Column() {
      Row({ space: 8 }) {
        Text((this.editId === 0 ? '添加' : '编辑') + kindLabel(this.kind))
          .fontSize(Ui.title).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).layoutWeight(1)
        ActionButton({ icon: $r('app.media.ui_close'), hint: '关闭编辑', locked: this.busy,
          onTap: (): void => { this.editorOpen = false; } })
      }.width('100%').padding({ left: 20, right: 12, top: 6, bottom: 6 })
      Divider().color($r('app.color.line'))
      Scroll() {
        Column({ space: 14 }) {
          if (this.kind === RecordKind.Task && this.editId === 0) {
            QwenPanel({ initiallyExpanded: this.openAi, locked: this.busy, onUse: (draft: TaskDraft): void => this.fillTask(draft) })
          }
          if (this.kind !== RecordKind.Availability) {
            PlannerField({ label: kindLabel(this.kind) + '名称', value: this.name,
              hint: this.kind === RecordKind.Course ? '如 软件工程' : '如 期末考试、高数作业', error: this.nameError,
              locked: this.busy, onValueChange: (value: string): void => { this.name = value; this.nameError = ''; } })
          }
          PickerField({ label: this.kind === RecordKind.Task ? '截止日期' : '日期',
            value: this.date, hint: 'YYYY-MM-DD', error: this.dateError, icon: $r('app.media.ui_course'),
            locked: this.busy, onPick: (): void => this.chooseDate(),
            onValueChange: (value: string): void => { this.date = value; this.dateError = ''; } })
          if (this.kind === RecordKind.Task) {
            Text('卡片颜色').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
            TaskColorPicker({ selected: this.colorIndex, busy: this.busy,
              onChoose: (index: number): void => {
                this.getUIContext().getFocusController().clearFocus();
                this.colorIndex = index;
              } })
            this.taskScheduleSettings()
          } else {
            this.timeRangeFields()
          }
          if (this.noticeError) {
            Text(this.notice).fontSize(Ui.caption).fontColor($r('app.color.danger'))
          }
        }.width('100%').padding(Ui.pad).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
      Divider().color($r('app.color.line'))
      Row({ space: 10 }) {
        if (this.kind === RecordKind.Course && this.editId > 0) {
          ActionButton({ icon: $r('app.media.ui_delete'), danger: true, hint: '删除本次课程', locked: this.busy,
            onTap: (): void => this.askDelete(RecordKind.Course, this.editId, this.name) })
        }
        Blank()
        ActionButton({ label: '取消', subdued: true, locked: this.busy,
          onTap: (): void => { this.editorOpen = false; } })
        ActionButton({ label: this.busy ? '保存中…' : '保存', primary: true, locked: this.busy,
          onTap: (): void => { this.saveRecord(); } })
      }.width('100%').padding({ left: Ui.pad, right: Ui.pad, top: 10, bottom: 16 })
    }.width('100%').constraintSize({ maxWidth: 640 }).height('100%')
      .backgroundColor($r('app.color.glass_surface')).backdropBlur(18)
  }

  @Builder
  private courseRepeatFields() {
    Column({ space: 10 }) {
      Row() {
        Text('按周重复').fontSize(Ui.body).fontColor($r('app.color.ink')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.courseRepeatOpen }).selectedColor($r('app.color.accent'))
          .accessibilityText('按周重复').enabled(!this.busy)
          .onChange((value: boolean): void => { if (value !== this.courseRepeatOpen) { this.toggleCourseRepeat(); } })
      }.width('100%').constraintSize({ minHeight: Ui.touch })
      if (this.courseRepeatOpen) {
        Text(`沿用所选日期的星期，按本学期第 1～${SEMESTER_WEEK_COUNT} 周录入。`)
          .fontSize(13).fontColor($r('app.color.muted'))
        Row({ space: 8 }) {
          Column() {
            PlannerField({ label: '起始周', value: this.courseRepeatFirst, numeric: true, locked: this.busy,
              onValueChange: (value: string): void => { this.courseRepeatFirst = value; this.courseRepeatError = ''; } })
          }.layoutWeight(1)
          Column() {
            PlannerField({ label: '结束周', value: this.courseRepeatLast, numeric: true, locked: this.busy,
              onValueChange: (value: string): void => { this.courseRepeatLast = value; this.courseRepeatError = ''; } })
          }.layoutWeight(1)
        }.width('100%')
        SegmentedTabs({ labels: ['每周', '单周', '双周'],
          selectedIndex: REPEAT_PATTERNS.indexOf(this.courseRepeatPattern), locked: this.busy,
          onSelect: (index: number): void => {
            this.courseRepeatPattern = REPEAT_PATTERNS[index];
            this.courseRepeatError = '';
          } })
        if (this.courseRepeatError !== '') {
          Text(this.courseRepeatError).fontSize(13).fontColor($r('app.color.danger'))
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private timeRangeFields() {
    if (this.kind === RecordKind.Course) {
      Select(SCHOOL_PERIODS.map((period): SelectOption => ({ value: period.label })))
        .value('按节次填入时间').font({ size: 14 }).fontColor($r('app.color.accent'))
        .backgroundColor($r('app.color.field')).borderRadius(Ui.controlRadius).width('100%').height(48)
        .optionFontColor($r('app.color.ink')).optionBgColor($r('app.color.surface'))
        .selectedOptionBgColor($r('app.color.accent_soft')).selectedOptionFontColor($r('app.color.accent'))
        .enabled(!this.busy).onSelect((index: number): void => {
          const period = SCHOOL_PERIODS[index];
          this.startTime = formatTime(this.week + period.start);
          this.endTime = formatTime(this.week + period.end);
          this.startError = '';
          this.endError = '';
        })
    }
    Row({ space: Ui.gap }) {
      Column() {
        this.timeField(true)
      }.layoutWeight(1)
      Column() {
        this.timeField(false)
      }.layoutWeight(1)
    }.width('100%').alignItems(VerticalAlign.Top)
    if (this.kind === RecordKind.Course) {
      PlannerField({ label: '教师（选填）', value: this.teacher, hint: '教师姓名', locked: this.busy,
        onValueChange: (value: string): void => { this.teacher = value; } })
      PlannerField({ label: '地点（选填）', value: this.location, hint: '如 301 教室', locked: this.busy,
        onValueChange: (value: string): void => { this.location = value; } })
      Text('课程颜色').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      CourseColorPicker({ selected: this.colorIndex, busy: this.busy,
        onChoose: (index: number): void => { this.colorIndex = index; } })
      if (this.editId === 0) {
        this.courseRepeatFields()
      }
    }
  }

  @Builder
  private recordActions(name: string, edit: () => void, remove: () => void) {
    Row({ space: 2 }) {
      ActionButton({ icon: $r('app.media.ui_edit'), hint: '编辑' + name, locked: this.busy, onTap: edit })
      ActionButton({ icon: $r('app.media.ui_delete'), hint: '删除' + name, danger: true, locked: this.busy, onTap: remove })
    }
  }

  @Builder
  private empty(title: string, hint: string) {
    Column({ space: 8 }) {
      Image(this.page === Page.Tasks ? $r('app.media.ui_task') :
        $r('app.media.ui_plan'))
        .width(28).height(28).fillColor($r('app.color.accent')).accessibilityLevel('no').margin({ bottom: 4 })
      Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink')).textAlign(TextAlign.Center)
      Text(hint).fontSize(Ui.caption).fontColor($r('app.color.muted')).textAlign(TextAlign.Center)
    }.constraintSize({ minHeight: 164 }).justifyContent(FlexAlign.Center).cardSurface()
  }

  @Builder
  private planPage() {
    Column({ space: 5 }) {
      WeekSwitcher({ weekStart: this.week, caption: semesterWeek(this.week) > 0 ?
        '第 ' + semesterWeek(this.week) + ' 周' : '规划周', busy: this.busy,
        onMove: (delta: number): void => this.moveWeek(delta),
        onToday: (): void => {
          const delta = (startOfBeijingWeek(currentMinute()) - this.week) / WEEK_MINUTES;
          if (delta !== 0) {
            this.moveWeek(delta);
          }
        } })
      Row({ space: 6 }) {
        Row().width(12).height(14).borderRadius(3).backgroundColor($r('app.color.course_0'))
          .border({ width: 0.5, color: $r('app.color.accent') })
        Text('课程').fontSize(Ui.caption).fontColor($r('app.color.ink'))
        Row().width(12).height(14).borderRadius(3).margin({ left: 6 }).backgroundColor($r('app.color.accent'))
        Text('学习安排').fontSize(Ui.caption).fontColor($r('app.color.ink'))
        Row().width(8).height(8).borderRadius(4).margin({ left: 6 })
          .border({ width: 1.2, color: $r('app.color.success') })
        Text('空闲').fontSize(Ui.caption).fontColor($r('app.color.ink'))
        Blank()
        ActionButton({ label: this.plannerOpen ? '收起' : '排程', showIcon: true,
          icon: $r('app.media.ui_next'), angle: this.plannerOpen ? -90 : 90, locked: this.busy,
          onTap: (): void => { this.plannerOpen = !this.plannerOpen; this.openAi = false; } })
      }.width('100%')
      if (this.plannerOpen) {
        QwenPanel({ planMode: true, locked: this.busy, weekStart: this.week, planEpoch: this.planEpoch,
          buildQuery: (preferences: string): PlanQuery =>
            buildPlanQuery(this.snapshot, this.week, Date.now(), preferences),
          onPlan: (query: PlanQuery, response: string): void => this.receivePlan(query, response),
          onLocalPlan: (): void => this.makePreview() })
      }
      if (this.previewReady) {
        Row({ space: 4 }) {
          Text('预览 · 未保存').fontSize(Ui.caption).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.warning')).layoutWeight(1)
          ActionButton({ label: '取消预览', locked: this.busy, onTap: (): void => {
            this.planEpoch++;
            this.clearPreview();
            this.message('');
          } })
          ActionButton({ label: '确认保存', primary: true, locked: this.busy, onTap: (): void => { this.confirmPlan(); } })
        }.width('100%')
      } else if (this.snapshot.plan?.weekStart === this.week && this.snapshot.inputRevision !== this.snapshot.planRevision) {
        Text('计划待调整 · 课表显示上次保存的安排，请重新排程。').fontSize(Ui.caption)
          .fontColor($r('app.color.warning')).width('100%').padding(10)
          .backgroundColor($r('app.color.warning_surface')).borderRadius(Ui.controlRadius)
      }
      CourseTimetable({ courses: this.weekCourses(), scheduled: this.gridSchedule(), nowMs: this.nowMs,
        preview: this.previewReady, weekStart: this.week, busy: this.busy, viewportHeight: this.viewportHeight,
        onCreate: (range: TimeRange): void => this.createCourseAt(range),
        onEdit: (course: Course): void => this.editCourse(course),
        onFree: (slot: TimeRange, period: TimeRange): void => this.chooseFreeHour(slot, period),
        onStudy: (item: ScheduledTask): void => this.inspectStudy(item) })
      this.courseList()
      if (this.previewReady) {
        if (this.previewSummary) {
          Text(this.previewSummary).fontSize(14).fontColor($r('app.color.ink')).width('100%')
            .padding(Ui.gap).backgroundColor($r('app.color.field')).borderRadius(Ui.controlRadius)
        }
        this.previewDifferences()
        this.planResults({ plan: this.preview, canLock: false })
      } else if (this.snapshot.plan !== null && this.snapshot.plan.weekStart === this.week) {
        this.planResults({ plan: this.snapshot.plan, canLock: true })
      }
    }.width('100%')
  }

  @Builder
  private previewDifferences() {
    if (this.previewChanges.length > 0 || (this.preview.lockWarnings?.length ?? 0) > 0) {
      Column({ space: 10 }) {
        Text('重排变化').fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        ForEach(this.preview.lockWarnings ?? [], (item: PlanLockWarning) => {
          Column({ space: 4 }) {
            Text(`锁定失效 · ${item.name}`).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.danger'))
            Text(`${rangeLabel(item.start, item.end)} · ${lockReasonLabel(item.reason)}`)
              .fontSize(13).fontColor($r('app.color.ink'))
          }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
          .backgroundColor($r('app.color.warning_surface')).borderRadius(Ui.controlRadius)
        }, (item: PlanLockWarning): string => `${item.taskId}/${item.start}/${item.end}/${item.reason}`)
        ForEach(this.previewChanges, (change: PlanTimeChange) => {
          Column({ space: 4 }) {
            Text(change.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
            Text(`原计划\n${planRangesLabel(change.before)}`).fontSize(13).fontColor($r('app.color.muted'))
            Text(`新预览\n${planRangesLabel(change.after)}`).fontSize(13).fontColor($r('app.color.accent'))
          }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
          .backgroundColor($r('app.color.field')).borderRadius(10)
        }, (change: PlanTimeChange): string => `${change.taskId}/${change.name}/${planRangesLabel(change.before)}/` +
          planRangesLabel(change.after))
      }.alignItems(HorizontalAlign.Start).cardSurface()
    }
  }

  @Builder
  private planResults($$: PlanView) {
    Column({ space: 10 }) {
      Row() {
        Text(this.previewReady ? '预览安排' : '已保存安排').fontSize(Ui.body).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink')).layoutWeight(1)
        ActionButton({ label: this.gridSchedule().length + ' 个时段', showIcon: true,
          icon: $r('app.media.ui_next'), angle: this.showStudyList ? -90 : 90, locked: this.busy,
          onTap: (): void => { this.showStudyList = !this.showStudyList; } })
      }.width('100%')
      if (this.showStudyList) {
        ForEach(this.gridSchedule(), (item: ScheduledTask) => {
          Row({ space: 8 }) {
            Column({ space: 4 }) {
              Text(item.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
              Text(this.dayLabel(item.start) + '  ' + formatTime(item.start) + '–' +
                (formatDate(item.start) === formatDate(item.end) ? '' : this.dayLabel(item.end) + ' ') + formatTime(item.end))
                .fontSize(14).fontColor($r('app.color.muted'))
              Row({ space: 4 }) {
                if (item.locked === true) {
                  Image($r('app.media.ui_lock')).width(15).height(15).fillColor($r('app.color.accent')).accessibilityLevel('no')
                  Text('已锁定 ·').fontSize(Ui.caption).fontColor($r('app.color.accent'))
                }
                if (this.previewReady && item.taskId < 0) {
                  Text('新任务 ·').fontSize(Ui.caption).fontColor($r('app.color.success'))
                }
                Text(item.durationMinutes + ' 分钟').fontSize(Ui.caption).fontColor($r('app.color.muted'))
              }
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            if ($$.canLock && this.canLockPlanItem(item)) {
              Column() {
                ActionButton({ label: item.locked === true ? '解锁' : '锁定',
                  hint: (item.locked === true ? '解锁' : '锁定') + item.name + rangeLabel(item.start, item.end),
                  locked: this.busy, onTap: (): void => { this.togglePlanLock(item); } })
                if (item.end * MINUTE_MS > this.nowMs) {
                  ActionButton({ label: '移出', danger: true, hint: '移出' + item.name + '的时段',
                    locked: this.busy, onTap: (): void => this.askRemoveAllocation(item) })
                }
              }
            }
          }.width('100%').padding(12).alignItems(VerticalAlign.Center)
            .backgroundColor(item.locked === true ? $r('app.color.accent_soft') : $r('app.color.field'))
            .borderRadius(Ui.controlRadius)
        }, (item: ScheduledTask): string => `${item.taskId}/${item.name}/${item.start}/${item.end}/${item.locked}`)
      }
      Divider().color($r('app.color.line')).margin({ top: 4, bottom: 4 })
      Row({ space: 8 }) {
        Text('未安排').fontSize(Ui.title).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Text(($$.plan.unscheduled.length + ($$.canLock ? this.pendingInPlan($$.plan).length : 0)) + ' 项').fontSize(Ui.caption)
          .fontColor(($$.plan.unscheduled.length > 0 || ($$.canLock && this.pendingInPlan($$.plan).length > 0)) ? $r('app.color.warning') : $r('app.color.muted'))
          .padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .backgroundColor(($$.plan.unscheduled.length > 0 || ($$.canLock && this.pendingInPlan($$.plan).length > 0)) ? $r('app.color.warning_surface') : $r('app.color.field'))
          .borderRadius(10)
      }
      ForEach($$.plan.unscheduled, (item: UnscheduledTask) => {
        Column({ space: 4 }) {
          Text(`${item.name} · ${item.durationMinutes} 分钟未安排`)
            .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text(unscheduledReasonLabel(item.reason))
            .fontSize(14).fontColor($r('app.color.warning'))
        }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
        .backgroundColor($r('app.color.warning_surface')).borderRadius(Ui.controlRadius)
      }, (item: UnscheduledTask): string => `${item.taskId}/${item.name}/${item.durationMinutes}/${item.reason}`)
      if ($$.canLock) {
        ForEach(this.pendingInPlan($$.plan), (option: ManualTaskOption) => {
          Row({ space: 8 }) {
            Text(option.task.name).fontSize(Ui.body).fontColor($r('app.color.ink')).layoutWeight(1)
            Text(option.minutes + ' 分钟待安排').fontSize(Ui.caption).fontColor($r('app.color.muted'))
          }.width('100%').padding(12).backgroundColor($r('app.color.field')).borderRadius(Ui.controlRadius)
        }, (option: ManualTaskOption): string => option.task.id + '/' + option.minutes + '/' + option.task.name)
      }
    }.alignItems(HorizontalAlign.Start).cardSurface()
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        this.header()
        Scroll(this.scroller) {
          Column({ space: Ui.gap }) {
            if (this.notice !== '') {
              Text(this.notice).fontSize(14)
                .fontColor(this.noticeError ? $r('app.color.danger') : $r('app.color.ink'))
                .width('100%').padding(12).borderRadius(10)
                .backgroundColor(this.noticeError ? $r('app.color.danger_surface') : $r('app.color.scheduled_surface'))
            }
            if (!this.ready) {
              if (!this.busy) {
                ChoiceButton({ label: '重新加载', primary: true, onTap: (): void => { this.initialize(); } })
              }
            } else if (this.page === Page.Today) {
              TodayView({ snapshot: this.snapshot, nowMs: this.nowMs, busy: this.busy,
                onAiPlan: (): void => this.openWeek(true),
                onAiTask: (): void => { this.navigate(Page.Tasks); this.newRecord(true); },
                onAiReview: (): void => this.navigate(Page.Review, true),
                onCourses: (): void => { this.openWeek(); },
                onCourse: (course: Course): void => {
                  this.openWeek(); this.editCourse(course);
                },
                onNewTask: (): void => { this.navigate(Page.Tasks); this.newRecord(); },
                onOpenFocus: (): void => this.navigate(Page.Focus), onReview: (): void => this.navigate(Page.Review),
                onPlan: (): void => this.openWeek(false, true), onTask: (id: number): void => this.openTask(id),
                onSelectFocus: (id: number): void => this.prepareFocus(id) })
            } else if (this.page === Page.Tasks) {
              this.tasksPage()
            } else if (this.page === Page.Week) {
              this.planPage()
            } else if (this.page === Page.Focus) {
              FocusView({ snapshot: this.snapshot, nowMs: this.nowMs, busy: this.busy,
                selectedTaskId: this.focusTaskId, settings: this.focusSettings, focusPlans: this.focusPlans,
                onNewTask: (): void => { this.navigate(Page.Tasks); this.newRecord(); },
                onSelectTask: (id: number): void => this.prepareFocus(id),
                onChangeTimer: (settings: FocusTimerSettings): void => { this.changeFocusTimer(settings); },
                onNextRound: (id: number): void => { this.updateData('开始下一轮', (r: PlannerRepository): Promise<void> =>
                  r.startNextPomodoro(id, Date.now()), ''); },
                onStart: (id: number): void => this.startFocus(id),
                onPause: (id: number): void => { this.updateData('暂停专注', (r: PlannerRepository): Promise<void> =>
                  r.pauseFocus(id, Date.now()), ''); },
                onResume: (id: number): void => { this.updateData('继续专注', (r: PlannerRepository): Promise<void> =>
                  r.resumeFocus(id, Date.now()), ''); },
                onSettle: (id: number, remainingMinutes?: number): void => { this.settleFocus(id, remainingMinutes); },
                onSaveFocusPlan: (plan: FocusPlanState): void => this.saveFocusPlan(plan) })
            } else if (this.page === Page.AiSettings) {
              QwenSettings()
            } else {
              ReviewView({ openAi: this.openAi, snapshot: this.snapshot, nowMs: this.nowMs, busy: this.busy,
                onTask: (id: number): void => this.openTask(id),
                onSaveGoal: (minutes: number): void => {
                  this.updateData('保存学习目标', (r: PlannerRepository): Promise<void> => r.saveWeeklyGoal(minutes),
                    '每周学习目标已保存。');
                } })
            }
          }.width('100%').constraintSize({ maxWidth: Ui.contentWidth })
            .padding({ left: Ui.pad, right: Ui.pad, top: Ui.gap, bottom: 28 })
        }.width('100%').layoutWeight(1).align(Alignment.Top)
          .onAreaChange((_old: Area, area: Area): void => { this.viewportHeight = Number(area.height); })
      }.height('100%').width('100%').backgroundColor($r('app.color.canvas'))
        .bindSheet($$this.manualOpen, this.manualSheet(), {
          height: 312, showClose: false, dragBar: false, backgroundColor: $r('app.color.surface'),
          onWillDismiss: (action: DismissSheetAction): void => { if (!this.busy) { action.dismiss(); } }
        })
        .enabled(!this.drawerOpen).accessibilityLevel(this.drawerOpen ? 'no-hide-descendants' : 'auto')
      if (this.drawerOpen) {
        Button({ type: ButtonType.Normal }) {
          Row().width('100%').height('100%')
        }.width('100%').height('100%').borderRadius(0).backgroundColor($r('app.color.drawer_scrim'))
          .accessibilityText('点击空白区域关闭菜单').onClick((): void => { this.drawerOpen = false; })
        this.drawer()
      }
    }.height('100%').width('100%')
      .bindSheet($$this.editorOpen, this.editorSheet(), {
        height: this.kind === RecordKind.Availability ? 348 :
          this.kind === RecordKind.Task && this.editId > 0 && !this.taskScheduleExpanded ? 552 : SheetSize.LARGE,
        showClose: false, dragBar: false, backgroundColor: $r('app.color.surface'),
        onWillDismiss: (action: DismissSheetAction): void => {
          if (!this.busy) {
            action.dismiss();
          }
        }
      })
  }
}
