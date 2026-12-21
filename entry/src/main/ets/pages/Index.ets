import { common } from '@kit.AbilityKit';
import { ChoiceButton, PlannerField } from '../components/PlannerControls';
import { TodayView, FocusView, ReviewView } from '../components/WorkbenchViews';
import { TaskCountdownGrid, TaskColorPicker } from '../components/TaskCountdownViews';
import { CourseTimetable, CourseColorPicker } from '../components/CourseTimetable';
import { SCHOOL_PERIODS, groupCoursesByName } from '../logic/Timetable';
import type { CourseGroup } from '../logic/Timetable';
import { buildSemesterCourses, semesterWeek, SEMESTER_COURSE_SET } from '../data/SemesterTimetable';
import { PlannerRepository } from '../data/PlannerRepository';
import { currentMinute, DAY_MINUTES, formatDate, formatTime, parseBeijing,
  startOfBeijingWeek, WEEK_MINUTES } from '../logic/BeijingTime';
import { generatePlan } from '../logic/Scheduler';
import { parseDuration, validateRange } from '../logic/Validation';
import { Availability, Course, PlanResult, PlannerSnapshot, Priority, RecordKind,
  ScheduledTask, Task, TimeRange, TaskCategory, UnscheduledReason, UnscheduledTask } from '../model/PlannerModels';

enum Page { Today, Tasks, Week, Focus, Review }
const PAGE_TITLES: string[] = ['今日', '任务', '周计划', '专注', '复盘'];
enum MenuDestination { Today, Tasks, Courses, Availability, Plan, Focus, Review }
interface MenuItem { label: string; destination: MenuDestination; }
const STUDY_MENU: MenuItem[] = [
  { label: '今日概览', destination: MenuDestination.Today },
  { label: '学习任务', destination: MenuDestination.Tasks },
  { label: '课程表', destination: MenuDestination.Courses },
  { label: '可学习时间', destination: MenuDestination.Availability },
  { label: '周计划', destination: MenuDestination.Plan }
];
const FOCUS_MENU: MenuItem[] = [
  { label: '专注计时', destination: MenuDestination.Focus },
  { label: '学习复盘', destination: MenuDestination.Review }
];

function emptySnapshot(): PlannerSnapshot {
  return { courses: [], tasks: [], archivedTasks: [], availability: [], inputRevision: 0,
    planRevision: -1, plan: null, activeFocus: null, focusSegments: [] };
}

interface PlanView {
  plan: PlanResult;
  heading: string;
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

@Styles function cardSurface() {
  .width('100%')
  .padding(18)
  .backgroundColor($r('app.color.glass_surface'))
  .backdropBlur(20)
  .borderRadius(20)
  .border({ width: 1.2, color: $r('app.color.glass_border') })
  .shadow({ radius: 18, color: '#16103B62', offsetX: 0, offsetY: 6 })
}

@Entry
@Component
struct Index {
  private repository: PlannerRepository | null = null;
  private clock: number = -1;
  private previewRevision: number = 0;
  private scroller: Scroller = new Scroller();
  @State drawerOpen: boolean = false;
  @State busy: boolean = false;
  @State ready: boolean = false;
  @State page: Page = Page.Today;
  @State nowMs: number = Date.now();
  @State snapshot: PlannerSnapshot = emptySnapshot();
  @State kind: RecordKind = RecordKind.Course;
  @State week: number = startOfBeijingWeek(currentMinute());
  @State preview: PlanResult = emptyPlan();
  @State previewReady: boolean = false;
  @State completedList: boolean = false;
  @State detailId: number = 0;
  @State manageWeek: boolean = false;
  @State editingCompleted: boolean = false;
  @State notice: string = '';
  @State noticeError: boolean = false;

  @State courseSheetOpen: boolean = false;
  @State taskSheetOpen: boolean = false;
  @State showCourseList: boolean = false;
  @State teacher: string = '';
  @State colorIndex: number = 0;
  @State editorOpen: boolean = false;
  @State editId: number = 0;
  @State name: string = '';
  @State location: string = '';
  @State date: string = '';
  @State startTime: string = '';
  @State endTime: string = '';
  @State duration: string = '';
  @State priority: Priority = Priority.Normal;
  @State category: TaskCategory = TaskCategory.Assignment;
  @State remaining: string = '';
  @State remainingError: string = '';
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
    return false;
  }

  onPageShow(): void {
    this.startClock();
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
      const semesterCourses = buildSemesterCourses();
      const added = await repository.importCoursesOnce(SEMESTER_COURSE_SET, semesterCourses);
      const snapshot = await repository.load();
      this.snapshot = snapshot;
      this.ready = true;
      this.message(added >= 0 ? `本学期课表已录入，共 ${semesterCourses.length} 次课程，新增 ${added} 次。` : '');
    } catch (error) {
      this.message('无法读取本地数据，请重试。', true);
      console.error(`Planner initialization failed: ${(error as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private navigate(page: Page): void {
    this.drawerOpen = false;
    this.taskSheetOpen = false;
    if (this.page !== page) {
      this.editorOpen = false;
      this.detailId = 0;
      this.manageWeek = false;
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
  }

  private taskDetail(): Task[] {
    return this.snapshot.tasks.concat(this.snapshot.archivedTasks).filter((t: Task): boolean => t.id === this.detailId);
  }

  private openWeek(): void {
    this.navigate(Page.Week);
    const current = startOfBeijingWeek(currentMinute());
    if (this.week !== current) {
      this.week = current;
      this.previewReady = false;
    }
  }

  private activeTask(id: number): boolean {
    return this.snapshot.activeFocus?.taskId === id;
  }

  private async updateData(action: (r: PlannerRepository) => Promise<void>, success: string): Promise<void> {
    const repository = this.repository;
    if (repository === null || !this.ready || this.busy) {
      return;
    }
    this.busy = true;
    this.message('');
    try {
      await action(repository);
      try {
        const snapshot = await repository.load();
        if (this.previewReady && this.previewRevision !== snapshot.inputRevision) {
          this.previewReady = false;
        }
        this.snapshot = snapshot;
        this.nowMs = Date.now();
        this.message(success);
      } catch (error) {
        this.ready = false;
        this.previewReady = false;
        this.message('记录已保存，请重新加载本地数据。', true);
      }
    } catch (error) {
      this.message('操作未完成，请检查当前任务状态后重试。', true);
      console.error(`Planner action failed: ${(error as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private startFocus(id: number): void {
    const active = this.snapshot.activeFocus;
    this.navigate(Page.Focus);
    if (active !== null) {
      if (active.taskId !== id) {
        this.message('请先结束当前专注，再开始另一项任务。');
      }
      return;
    }
    this.updateData((r: PlannerRepository): Promise<void> => r.startFocus(id, Date.now()), '');
  }

  private message(text: string, error: boolean = false): void {
    this.noticeError = error;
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

  private newRecord(): void {
    this.editId = 0;
    this.editingCompleted = false;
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
    this.category = TaskCategory.Unclassified;
    this.remaining = '';
    this.clearFieldErrors();
    this.courseSheetOpen = this.kind === RecordKind.Course;
    this.taskSheetOpen = this.kind === RecordKind.Task;
    this.editorOpen = this.kind === RecordKind.Availability;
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
    this.colorIndex = item.colorIndex ?? 0;
    this.editingCompleted = item.completedAt != null;
    this.category = item.category ?? TaskCategory.Unclassified;
    this.remaining = `${item.remainingMinutes ?? item.durationMinutes}`;
  }

  private editAvailability(item: Availability): void {
    this.newRecord();
    this.editId = item.id;
    this.date = formatDate(item.start);
    this.startTime = formatTime(item.start);
    this.endTime = formatTime(item.end);
  }

  private selectKind(kind: RecordKind): void {
    if (this.kind !== kind) {
      this.editorOpen = false;
      this.kind = kind;
      this.message('');
      this.scroller.scrollEdge(Edge.Top);
    }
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
    try {
      if (this.kind === RecordKind.Task) {
        const validDate = !Number.isNaN(parseBeijing(this.date, '00:00'));
        const deadline = parseBeijing(this.date, this.endTime);
        const duration = parseDuration(this.duration);
        this.dateError = validDate ? '' : '请输入有效截止日期，例如 2026-11-09。';
        this.endError = validDate && Number.isNaN(deadline) ? '请输入截止时间，例如 21:00。' : '';
        this.durationError = Number.isNaN(duration) ? '请输入 1～1440 的整数。' : '';
        const remaining = this.editingCompleted ? 0 : (this.editId === 0 ? duration : parseDuration(this.remaining));
        this.remainingError = Number.isNaN(remaining) ? '请输入 1～1440 的整数。' : '';
        if (this.nameError !== '' || Number.isNaN(deadline) || Number.isNaN(duration) || Number.isNaN(remaining)) {
          return;
        }
        await repository.saveTask({ id: this.editId, name: name, deadline: deadline,
          durationMinutes: duration, priority: this.priority, category: this.category, remainingMinutes: remaining,
          colorIndex: this.colorIndex });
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
          await repository.saveCourse({ id: this.editId, name: name, location: this.location.trim(),
            start: range.start, end: range.end, teacher: this.teacher.trim(), colorIndex: this.colorIndex });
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
      await this.refreshAfterEdit(repository, '记录已保存。');
    } catch (error) {
      this.message('记录保存失败，请重试。', true);
      console.error(`Planner record save failed: ${(error as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private async refreshAfterEdit(repository: PlannerRepository, success: string): Promise<void> {
    const hadPreview = this.previewReady;
    this.previewReady = false;
    this.editorOpen = false;
    this.courseSheetOpen = false; this.taskSheetOpen = false;
    try {
      this.snapshot = await repository.load();
      this.message(hadPreview ? `${success} 原预览已失效，请重新生成计划。` : success);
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
      secondaryButton: { value: '删除', action: (): void => { this.deleteRecord(kind, id); } }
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
      this.detailId = 0;
      await this.refreshAfterEdit(repository, '记录已删除。');
    } catch (error) {
      this.message('记录删除失败，请重试。', true);
      console.error(`Planner record delete failed: ${(error as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private moveWeek(weeks: number): void {
    this.week += weeks * WEEK_MINUTES;
    this.editorOpen = false;
    this.previewReady = false;
    this.message('');
  }

  private makePreview(): void {
    this.preview = generatePlan(this.snapshot.courses, this.snapshot.tasks, this.snapshot.availability, this.week, Date.now());
    this.previewRevision = this.snapshot.inputRevision;
    this.previewReady = true;
    this.message('');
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
    this.busy = true;
    try {
      if (await repository.savePlan(this.preview, this.previewRevision)) {
        this.previewReady = false;
        await this.refreshAfterEdit(repository, '学习计划已保存。');
      } else {
        await this.refreshAfterEdit(repository, '录入数据已更新。');
      }
    } catch (error) {
      this.message('计划保存失败，请重试。', true);
      console.error(`Planner plan save failed: ${(error as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private selectWeekList(kind: RecordKind): void {
    this.manageWeek = true;
    this.selectKind(kind);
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

  private weekAvailability(): Availability[] {
    return this.snapshot.availability.filter((w: Availability): boolean =>
      w.start < this.week + WEEK_MINUTES && w.end > this.week);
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
    Row({ space: 10 }) {
      Button({ type: ButtonType.Normal }) {
        Column({ space: 4 }) {
          Row().width(22).height(2).borderRadius(1).backgroundColor($r('app.color.ink'))
          Row().width(22).height(2).borderRadius(1).backgroundColor($r('app.color.ink'))
          Row().width(22).height(2).borderRadius(1).backgroundColor($r('app.color.ink'))
        }.width(44).height(44).justifyContent(FlexAlign.Center)
      }.width(44).height(44).borderRadius(10).backgroundColor($r('app.color.field'))
        .accessibilityText('打开功能菜单').enabled(!this.busy)
        .onClick((): void => { this.drawerOpen = true; })
      Column({ space: 2 }) {
        Text(this.pageTitle())
          .fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Text('个人学习与日程规划').fontSize(12).fontColor($r('app.color.muted'))
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
    }.width('100%').padding({ top: 12, bottom: 12, left: 20, right: 20 })
      .border({ width: { bottom: 1 }, color: $r('app.color.line') }).backgroundColor($r('app.color.surface'))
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
    if (!this.manageWeek) {
      return MenuDestination.Plan;
    }
    return this.kind === RecordKind.Course ? MenuDestination.Courses : MenuDestination.Availability;
  }

  private selectMenu(destination: MenuDestination): void {
    this.editorOpen = false;
    this.courseSheetOpen = false; this.taskSheetOpen = false;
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
    } else {
      this.navigate(Page.Week);
      this.manageWeek = destination !== MenuDestination.Plan;
      this.kind = destination === MenuDestination.Availability ? RecordKind.Availability : RecordKind.Course;
    }
  }

  private pageTitle(): string {
    if (this.page === Page.Today) {
      return '学程 · 学习工作台';
    }
    if (this.page === Page.Week && this.manageWeek) {
      return this.kind === RecordKind.Course ? '课程表' : '可学习时间';
    }
    return PAGE_TITLES[this.page];
  }

  @Builder
  private menuGroup(items: MenuItem[]) {
    ForEach(items, (item: MenuItem) => {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 12 }) {
          Row().width(3).height(18).borderRadius(2)
            .backgroundColor(this.menuDestination() === item.destination ? $r('app.color.sidebar_accent') : Color.Transparent)
          Text(item.label).fontSize(17)
            .fontWeight(this.menuDestination() === item.destination ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(this.menuDestination() === item.destination ?
              $r('app.color.sidebar_accent') : $r('app.color.sidebar_ink'))
            .layoutWeight(1).textAlign(TextAlign.Start)
          if (this.menuDestination() === item.destination) {
            Text('✓').fontSize(16).fontColor($r('app.color.sidebar_accent'))
          }
        }.width('100%').padding({ left: 12, right: 14, top: 14, bottom: 14 })
      }.width('100%').constraintSize({ minHeight: 48 }).borderRadius(12)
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
            Stack({ alignContent: Alignment.Center }) {
              Row().width(20).height(2).borderRadius(1).backgroundColor($r('app.color.sidebar_ink'))
                .rotate({ angle: 45 })
              Row().width(20).height(2).borderRadius(1).backgroundColor($r('app.color.sidebar_ink'))
                .rotate({ angle: -45 })
            }.width(24).height(24).accessibilityLevel('no-hide-descendants')
          }.width(44).height(44).padding(0).flexShrink(0).borderRadius(10)
            .backgroundColor($r('app.color.sidebar_surface'))
            .accessibilityText('关闭功能菜单').onClick((): void => { this.drawerOpen = false; })
        }.width('100%')
        Divider().color($r('app.color.sidebar_line'))
        Scroll() {
          Column({ space: 6 }) {
            Text('学习工作台').fontSize(13).fontColor($r('app.color.sidebar_muted')).padding({ top: 4, bottom: 8, left: 12 })
            this.menuGroup(STUDY_MENU)
            Text('专注与复盘').fontSize(13).fontColor($r('app.color.sidebar_muted')).padding({ top: 20, bottom: 8, left: 12 })
            this.menuGroup(FOCUS_MENU)
          }.width('100%').alignItems(HorizontalAlign.Start)
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).align(Alignment.Top)
      }.width('82%').constraintSize({ maxWidth: 300 }).height('100%').padding(16)
        .backgroundColor($r('app.color.sidebar_surface'))
      Blank().layoutWeight(1).height('100%').accessibilityText('关闭功能菜单')
        .onClick((): void => { this.drawerOpen = false; })
    }.width('100%').height('100%').alignItems(VerticalAlign.Top)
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
        ChoiceButton({ label: '返回当前专注', selected: true, locked: this.busy,
          onTap: (): void => this.navigate(Page.Focus) })
      } else {
        if (item.completedAt == null) {
          Row({ space: 8 }) {
            Column() {
              ChoiceButton({ label: '开始专注', selected: true, locked: this.busy,
                onTap: (): void => this.startFocus(item.id) })
            }.layoutWeight(1)
            Column() {
              ChoiceButton({ label: '标记完成', locked: this.busy,
                onTap: (): void => {
                  this.getUIContext().showAlertDialog({
                    title: '标记为已完成？', message: item.name,
                    primaryButton: { value: '取消', action: (): void => {} },
                    secondaryButton: { value: '完成', action: (): void => {
                      this.updateData((r: PlannerRepository): Promise<void> => r.completeTask(item.id, Date.now()), '任务已完成。');
                    } }
                  });
                } })
            }.layoutWeight(1)
          }.width('100%')
        }
        this.recordActions((): void => this.editTask(item), (): void => this.askDelete(RecordKind.Task, item.id, item.name))
      }
    }.alignItems(HorizontalAlign.Start).cardSurface()
  }

  @Builder
  private tasksPage() {
    Column({ space: 12 }) {
      if (this.detailId > 0) {
        ChoiceButton({ label: '返回任务列表', locked: this.busy,
          onTap: (): void => { this.detailId = 0; } })
        ForEach(this.taskDetail(), (item: Task) => {
          this.taskCard(item, this.snapshot.archivedTasks.some((t: Task): boolean => t.id === item.id))
        }, (item: Task): string => this.taskKey(item))
      } else {
        Row({ space: 12 }) {
          Text('学习任务').fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).layoutWeight(1)
          Button('添加', { type: ButtonType.Normal }).constraintSize({ minHeight: 44, minWidth: 68 })
            .fontSize(14).fontColor($r('app.color.accent')).backgroundColor($r('app.color.field')).borderRadius(12)
            .accessibilityText('添加学习任务').enabled(!this.busy).onClick((): void => this.newRecord())
        }.width('100%')
        Row({ space: 8 }) {
          Column() {
            ChoiceButton({ label: '待完成', selected: !this.completedList, locked: this.busy,
              onTap: (): void => { this.completedList = false; } })
          }.layoutWeight(1)
          Column() {
            ChoiceButton({ label: '已完成', selected: this.completedList, locked: this.busy,
              onTap: (): void => { this.completedList = true; } })
          }.layoutWeight(1)
        }.width('100%')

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
  private weekRecords() {
    if (this.kind === RecordKind.Course) {
      Text(`本周 ${this.weekCourseGroups().length} 门 · ${this.weekCourses().length} 次课程 · 共 ${this.snapshot.courses.length} 次已录入`)
        .fontSize(14).fontColor($r('app.color.muted'))
      ChoiceButton({ label: '新增课程', selected: true, locked: this.busy,
        onTap: (): void => this.createCourseAt({ start: this.week + 8 * 60, end: this.week + 9 * 60 + 45 }) })
      CourseTimetable({ courses: this.weekCourses(), weekStart: this.week, busy: this.busy,
        onCreate: (range: TimeRange): void => this.createCourseAt(range),
        onEdit: (course: Course): void => this.editCourse(course) })
      ChoiceButton({ label: this.showCourseList ? '收起课程列表' : '查看课程列表', locked: this.busy,
        onTap: (): void => { this.showCourseList = !this.showCourseList; } })
      if (this.showCourseList) {
        ForEach(this.weekCourseGroups(), (group: CourseGroup) => {
          this.courseGroupCard(group)
        }, (group: CourseGroup): string => this.courseGroupKey(group))
      }
    } else {
      if (this.editorOpen) {
        this.editor()
      } else {
        ChoiceButton({ label: '新增可学习时段', selected: true, locked: this.busy,
          onTap: (): void => this.newRecord() })
      }
      if (this.weekAvailability().length === 0) {
        this.empty('本周还没有可学习时间', '可以在同一天录入多个时段。')
      }
      ForEach(this.weekAvailability(), (item: Availability) => {
        this.recordCard('可学习时段', rangeLabel(item.start, item.end), (): void => this.editAvailability(item),
          (): void => this.askDelete(RecordKind.Availability, item.id, rangeLabel(item.start, item.end)))
      }, (item: Availability): string => `${item.id}/${item.start}/${item.end}`)
    }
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
          Button('编辑', { type: ButtonType.Normal }).width(52).constraintSize({ minHeight: 44 })
            .padding({ left: 6, right: 6 }).fontSize(13).borderRadius(10).flexShrink(0)
            .backgroundColor($r('app.color.field')).fontColor($r('app.color.ink'))
            .accessibilityText('编辑' + group.name + '，' + rangeLabel(item.start, item.end))
            .enabled(!this.busy).onClick((): void => this.editCourse(item))
          Button('删除', { type: ButtonType.Normal }).width(52).constraintSize({ minHeight: 44 })
            .padding({ left: 6, right: 6 }).fontSize(13).borderRadius(10).flexShrink(0)
            .backgroundColor($r('app.color.warning_surface')).fontColor($r('app.color.danger'))
            .accessibilityText('删除' + group.name + '，' + rangeLabel(item.start, item.end))
            .enabled(!this.busy).onClick((): void => this.askDelete(RecordKind.Course, item.id,
              item.name + '\n' + rangeLabel(item.start, item.end)))
        }.width('100%').padding({ top: 6, bottom: 6 }).alignItems(VerticalAlign.Center)
      }, (item: Course): string => String(item.id))
    }.alignItems(HorizontalAlign.Start).cardSurface()
  }

  @Builder
  private courseSheet() {
    Scroll() {
      Column({ space: 12 }) {
        this.editor()
        if (this.editId > 0) {
          ChoiceButton({ label: '删除本次课程', locked: this.busy,
            onTap: (): void => this.askDelete(RecordKind.Course, this.editId, this.name) })
        }
      }.width('100%').padding(16)
    }.width('100%').height('100%')
  }

  private chooseTaskDate(): void {
    this.getUIContext().getFocusController().clearFocus();
    const fallback = formatDate(currentMinute());
    const date = Number.isNaN(parseBeijing(this.date, '00:00')) ? fallback : this.date;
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

  private updateTaskDuration(value: string): void {
    const previous = this.duration;
    this.duration = value;
    this.durationError = '';
    if (this.editId > 0 && !this.editingCompleted && this.remaining === previous) {
      this.remaining = value;
      this.remainingError = '';
    }
  }

  @Builder
  private taskSheet() {
    Column() {
      Row({ space: 12 }) {
        Text(this.editId === 0 ? '添加学习任务' : '编辑学习任务').fontSize(20).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink')).layoutWeight(1)
        Button({ type: ButtonType.Normal }) {
          Stack({ alignContent: Alignment.Center }) {
            Row().width(18).height(2).borderRadius(1).backgroundColor($r('app.color.muted')).rotate({ angle: 45 })
            Row().width(18).height(2).borderRadius(1).backgroundColor($r('app.color.muted')).rotate({ angle: -45 })
          }.width(24).height(24).accessibilityLevel('no-hide-descendants')
        }.width(44).height(44).padding(0).borderRadius(10).backgroundColor($r('app.color.surface'))
          .accessibilityText('关闭任务编辑').enabled(!this.busy)
          .onClick((): void => { this.taskSheetOpen = false; })
      }.width('100%').padding({ left: 20, right: 12, top: 8, bottom: 8 })
      Divider().color($r('app.color.line'))
      Scroll() {
        Column({ space: 18 }) {
          PlannerField({ label: '名称', value: this.name, hint: '如 期末考试 / 高数作业', error: this.nameError,
            locked: this.busy, onValueChange: (value: string): void => { this.name = value; this.nameError = ''; } })
          Column({ space: 8 }) {
            Text('截止日期').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
            Button({ type: ButtonType.Normal }) {
              Row({ space: 12 }) {
                Text(this.date).fontSize(16).fontColor($r('app.color.ink')).layoutWeight(1).textAlign(TextAlign.Start)
                Image($r('app.media.task_calendar')).width(20).height(20).fillColor($r('app.color.muted'))
                  .accessibilityLevel('no')
              }.width('100%').padding({ left: 14, right: 14 })
            }.width('100%').height(52).padding(0).borderRadius(12).backgroundColor($r('app.color.field'))
              .border({ width: 1, color: this.dateError === '' ? $r('app.color.line') : $r('app.color.danger') }).borderRadius(12)
              .accessibilityText('选择任务截止日期，' + this.date).enabled(!this.busy)
              .onClick((): void => this.chooseTaskDate())
            if (this.dateError !== '') {
              Text(this.dateError).fontSize(13).fontColor($r('app.color.danger'))
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
          PlannerField({ label: '截止时间', value: this.endTime, hint: 'HH:mm，默认 23:59', error: this.endError,
            locked: this.busy, onValueChange: (value: string): void => { this.endTime = value; this.endError = ''; } })
          PlannerField({ label: '预计耗时（分钟）', value: this.duration, hint: '1～1440，默认 60',
            error: this.durationError, numeric: true, locked: this.busy,
            onValueChange: (value: string): void => this.updateTaskDuration(value) })
          if (this.editId > 0 && !this.editingCompleted) {
            PlannerField({ label: '剩余耗时（分钟）', value: this.remaining, hint: '1～1440',
              error: this.remainingError, numeric: true, locked: this.busy,
              onValueChange: (value: string): void => { this.remaining = value; this.remainingError = ''; } })
          }
          Column({ space: 8 }) {
            Text('优先级').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
            Row({ space: 8 }) {
              Button('低', { type: ButtonType.Normal }).layoutWeight(1).height(42).borderRadius(18)
                .fontSize(14).fontWeight(this.priority === Priority.Low ? FontWeight.Bold : FontWeight.Medium)
                .fontColor(this.priority === Priority.Low ? $r('app.color.on_accent') : $r('app.color.ink'))
                .backgroundColor(this.priority === Priority.Low ? $r('app.color.accent') : $r('app.color.field'))
                .border({ width: 1, color: this.priority === Priority.Low ? $r('app.color.accent') : $r('app.color.glass_border') })
                .enabled(!this.busy).onClick((): void => this.choosePriority(Priority.Low))
              Button('中', { type: ButtonType.Normal }).layoutWeight(1).height(42).borderRadius(18)
                .fontSize(14).fontWeight(this.priority === Priority.Normal ? FontWeight.Bold : FontWeight.Medium)
                .fontColor(this.priority === Priority.Normal ? $r('app.color.on_accent') : $r('app.color.ink'))
                .backgroundColor(this.priority === Priority.Normal ? $r('app.color.accent') : $r('app.color.field'))
                .border({ width: 1, color: this.priority === Priority.Normal ? $r('app.color.accent') : $r('app.color.glass_border') })
                .enabled(!this.busy).onClick((): void => this.choosePriority(Priority.Normal))
              Button('高', { type: ButtonType.Normal }).layoutWeight(1).height(42).borderRadius(18)
                .fontSize(14).fontWeight(this.priority === Priority.High ? FontWeight.Bold : FontWeight.Medium)
                .fontColor(this.priority === Priority.High ? $r('app.color.on_accent') : $r('app.color.ink'))
                .backgroundColor(this.priority === Priority.High ? $r('app.color.accent') : $r('app.color.field'))
                .border({ width: 1, color: this.priority === Priority.High ? $r('app.color.accent') : $r('app.color.glass_border') })
                .enabled(!this.busy).onClick((): void => this.choosePriority(Priority.High))
            }.width('100%')
          }.width('100%').alignItems(HorizontalAlign.Start)
          Column({ space: 10 }) {
            Text('颜色').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
            TaskColorPicker({ selected: this.colorIndex, busy: this.busy,
              onChoose: (index: number): void => {
                this.getUIContext().getFocusController().clearFocus();
                this.colorIndex = index;
              } })
          }.width('100%').alignItems(HorizontalAlign.Start)
          if (this.noticeError) {
            Text(this.notice).fontSize(13).fontColor($r('app.color.danger'))
          }
        }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
      Divider().color($r('app.color.line'))
      Row({ space: 10 }) {
        Blank()
        Button('取消', { type: ButtonType.Normal }).constraintSize({ minHeight: 46, minWidth: 80 })
          .fontSize(15).fontColor($r('app.color.ink')).backgroundColor($r('app.color.field')).borderRadius(23)
          .border({ width: 1, color: $r('app.color.glass_border') })
          .enabled(!this.busy).onClick((): void => { this.taskSheetOpen = false; })
        Button(this.busy ? '正在保存…' : '保存', { type: ButtonType.Normal })
          .constraintSize({ minHeight: 46, minWidth: 104 }).fontSize(15).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.on_accent')).backgroundColor($r('app.color.accent')).borderRadius(23)
          .enabled(!this.busy).onClick((): void => { this.saveRecord(); })
      }.width('100%').padding({ left: 20, right: 20, top: 14, bottom: 18 })
    }.width('100%').height('100%').backgroundColor($r('app.color.glass_surface')).backdropBlur(24)
  }

  @Builder
  private editor() {
    Column({ space: 12 }) {
      Text(`${this.editId === 0 ? '新增' : '编辑'}${kindLabel(this.kind)}`)
        .fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      if (this.kind !== RecordKind.Availability) {
        PlannerField({ label: this.kind === RecordKind.Course ? '课程名称' : '任务名称', value: this.name,
          hint: this.kind === RecordKind.Course ? '例如 软件工程' : '例如 高数作业', error: this.nameError,
          locked: this.busy, onValueChange: (value: string): void => { this.name = value; this.nameError = ''; } })
      }
      PlannerField({ label: this.kind === RecordKind.Task ? '截止日期' : '日期', value: this.date,
        hint: 'YYYY-MM-DD', error: this.dateError, locked: this.busy,
        onValueChange: (value: string): void => { this.date = value; this.dateError = ''; } })
      if (this.kind === RecordKind.Course) {
        Text('节次快捷填入').fontSize(14).fontColor($r('app.color.ink'))
        Select(SCHOOL_PERIODS.map((period): SelectOption => ({ value: period.label })))
          .value('选择节次，也可手动修改时间').font({ size: 14 }).width('100%')
          .onSelect((index: number): void => {
            const period = SCHOOL_PERIODS[index];
            this.startTime = formatTime(this.week + period.start);
            this.endTime = formatTime(this.week + period.end);
            this.startError = '';
            this.endError = '';
          })
      }
      if (this.kind !== RecordKind.Task) {
        PlannerField({ label: '开始时间', value: this.startTime, hint: 'HH:mm，例如 19:00', error: this.startError,
          locked: this.busy, onValueChange: (value: string): void => { this.startTime = value; this.startError = ''; } })
        PlannerField({ label: '结束时间', value: this.endTime,
          hint: 'HH:mm，例如 21:00', error: this.endError, locked: this.busy,
          onValueChange: (value: string): void => { this.endTime = value; this.endError = ''; } })
      }
      if (this.kind === RecordKind.Course) {
        PlannerField({ label: '教师（选填）', value: this.teacher, hint: '教师姓名', locked: this.busy,
          onValueChange: (value: string): void => { this.teacher = value; } })
        Text('课程颜色').fontSize(14).fontColor($r('app.color.ink'))
        CourseColorPicker({ selected: this.colorIndex, busy: this.busy,
          onChoose: (index: number): void => { this.colorIndex = index; } })
        PlannerField({ label: '地点（选填）', value: this.location, hint: '例如 301 教室', locked: this.busy,
          onValueChange: (value: string): void => { this.location = value; } })
      }
      Row({ space: 8 }) {
        Column() {
          ChoiceButton({ label: '取消', locked: this.busy, onTap: (): void => { this.editorOpen = false; this.courseSheetOpen = false; this.taskSheetOpen = false; } })
        }.layoutWeight(1)
        Column() {
          ChoiceButton({ label: this.busy ? '正在保存…' : '保存记录', selected: true, locked: this.busy,
            onTap: (): void => { this.saveRecord(); } })
        }.layoutWeight(2)
      }.width('100%')
    }.alignItems(HorizontalAlign.Start).cardSurface()
  }

  @Builder
  private recordCard(name: string, detail: string, edit: () => void, remove: () => void) {
    Column({ space: 8 }) {
      Text(name).fontSize(17).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      Text(detail).fontSize(14).fontColor($r('app.color.muted'))
      this.recordActions(edit, remove)
    }.alignItems(HorizontalAlign.Start).cardSurface()
  }

  @Builder
  private recordActions(edit: () => void, remove: () => void) {
      Row({ space: 8 }) {
        Button('编辑', { type: ButtonType.Normal })
          .constraintSize({ minHeight: 48, minWidth: 64 })
          .backgroundColor($r('app.color.field')).fontColor($r('app.color.ink')).borderRadius(10)
          .enabled(!this.busy).onClick(edit)
        Button('删除', { type: ButtonType.Normal })
          .constraintSize({ minHeight: 48, minWidth: 64 })
          .backgroundColor($r('app.color.warning_surface')).fontColor($r('app.color.danger')).borderRadius(10)
          .enabled(!this.busy).onClick(remove)
      }.justifyContent(FlexAlign.End).width('100%')
  }

  @Builder
  private empty(title: string, hint: string) {
    Column({ space: 6 }) {
      Text(title).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      Text(hint).fontSize(14).fontColor($r('app.color.muted'))
    }.alignItems(HorizontalAlign.Start).cardSurface()
  }

  @Builder
  private planPage() {
    Column({ space: 12 }) {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text(semesterWeek(this.week) > 0 ? `第${semesterWeek(this.week)}周` : '规划周')
            .fontSize(14).fontColor($r('app.color.muted')).layoutWeight(1)
          Button('<<', { type: ButtonType.Normal }).width(44).height(44).padding(0).borderRadius(10)
            .fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
            .backgroundColor($r('app.color.field')).flexShrink(0).accessibilityText('上一周')
            .enabled(!this.busy).onClick((): void => this.moveWeek(-1))
          Button('>>', { type: ButtonType.Normal }).width(44).height(44).padding(0).borderRadius(10)
            .fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
            .backgroundColor($r('app.color.field')).flexShrink(0).accessibilityText('下一周')
            .enabled(!this.busy).onClick((): void => this.moveWeek(1))
        }.width('100%')
        Text(`${formatDate(this.week)}  至  ${formatDate(this.week + 6 * DAY_MINUTES)}`)
          .fontSize(17).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Row({ space: 6 }) {
          Column() {
            ChoiceButton({ label: '安排', selected: !this.manageWeek, locked: this.busy,
              onTap: (): void => { this.manageWeek = false; this.editorOpen = false; } })
          }.layoutWeight(1)
          Column() {
            ChoiceButton({ label: '课程', selected: this.manageWeek && this.kind === RecordKind.Course, locked: this.busy,
              onTap: (): void => this.selectWeekList(RecordKind.Course) })
          }.layoutWeight(1)
          Column() {
            ChoiceButton({ label: '可学习时间', selected: this.manageWeek && this.kind === RecordKind.Availability,
              locked: this.busy, onTap: (): void => this.selectWeekList(RecordKind.Availability) })
          }.layoutWeight(1.4)
        }.width('100%')
      }.alignItems(HorizontalAlign.Start).cardSurface()

      if (!this.manageWeek) {
        ChoiceButton({ label: '生成预览', selected: true, locked: this.busy, onTap: (): void => this.makePreview() })
      }
      if (this.manageWeek) {
        this.weekRecords()
      } else if (this.previewReady) {
        this.planResults({ plan: this.preview, heading: '计划预览 · 未保存' })
        ChoiceButton({ label: this.busy ? '正在保存…' : '确认保存', selected: true, locked: this.busy,
          onTap: (): void => { this.confirmPlan(); } })
      } else if (this.snapshot.plan !== null && this.snapshot.plan.weekStart === this.week) {
        this.planResults({ plan: this.snapshot.plan, heading: this.snapshot.inputRevision !== this.snapshot.planRevision ? '已保存计划 · 待更新' : '已保存计划' })
        if (this.snapshot.inputRevision !== this.snapshot.planRevision) {
          Text('录入数据已变更，请重新生成预览。').fontSize(14).fontColor($r('app.color.danger'))
        }
      } else {
        this.empty('本周还没有计划', '录入待办与可学习时间后，点击「生成预览」。')
      }
    }.width('100%')
  }

  @Builder
  private planResults($$: PlanView) {
    Column({ space: 10 }) {
      Text($$.heading).fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      Text(`已安排 ${$$.plan.scheduled.length} 项`).fontSize(15).fontColor($r('app.color.accent'))
      if ($$.plan.scheduled.length === 0) {
        Text('本周没有已安排任务。').fontSize(14).fontColor($r('app.color.muted'))
      }
      ForEach($$.plan.scheduled, (item: ScheduledTask) => {
        Column({ space: 4 }) {
          Text(item.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text(`${rangeLabel(item.start, item.end)} · ${item.durationMinutes} 分钟`)
            .fontSize(14).fontColor($r('app.color.muted'))
        }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
        .backgroundColor($r('app.color.scheduled_surface')).borderRadius(10)
      }, (item: ScheduledTask): string => `${item.taskId}/${item.name}/${item.start}/${item.end}`)
      Text(`未安排 ${$$.plan.unscheduled.length} 项`).fontSize(15).fontColor($r('app.color.danger'))
      if ($$.plan.unscheduled.length === 0) {
        Text('没有待处理的排程问题。').fontSize(14).fontColor($r('app.color.muted'))
      }
      ForEach($$.plan.unscheduled, (item: UnscheduledTask) => {
        Column({ space: 4 }) {
          Text(`${item.name} · ${item.durationMinutes} 分钟`)
            .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text(item.reason === UnscheduledReason.Overdue ? '已过期' : '本周截止前无足够的连续空闲时间')
            .fontSize(14).fontColor($r('app.color.danger'))
        }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
        .backgroundColor($r('app.color.warning_surface')).borderRadius(10)
      }, (item: UnscheduledTask): string => `${item.taskId}/${item.name}/${item.durationMinutes}/${item.reason}`)
    }.alignItems(HorizontalAlign.Start).cardSurface()
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        this.header()
        Scroll(this.scroller) {
          Column({ space: 12 }) {
            if (this.notice !== '') {
              Text(this.notice).fontSize(14)
                .fontColor(this.noticeError ? $r('app.color.danger') : $r('app.color.ink'))
                .width('100%').padding(12).borderRadius(10)
                .backgroundColor(this.noticeError ? $r('app.color.warning_surface') : $r('app.color.scheduled_surface'))
            }
            if (!this.ready) {
              if (!this.busy) {
                ChoiceButton({ label: '重新加载', selected: true, onTap: (): void => { this.initialize(); } })
              }
            } else if (this.page === Page.Today) {
              TodayView({ snapshot: this.snapshot, nowMs: this.nowMs, busy: this.busy,
                onCourses: (): void => { this.openWeek(); this.selectWeekList(RecordKind.Course); },
                onCourse: (course: Course): void => {
                  this.openWeek(); this.selectWeekList(RecordKind.Course); this.editCourse(course);
                },
                onNewTask: (): void => { this.navigate(Page.Tasks); this.newRecord(); },
                onOpenFocus: (): void => this.navigate(Page.Focus), onReview: (): void => this.navigate(Page.Review),
                onPlan: (): void => this.openWeek(), onTask: (id: number): void => this.openTask(id),
                onStart: (id: number): void => this.startFocus(id) })
            } else if (this.page === Page.Tasks) {
              this.tasksPage()
            } else if (this.page === Page.Week) {
              this.planPage()
            } else if (this.page === Page.Focus) {
              FocusView({ snapshot: this.snapshot, nowMs: this.nowMs, busy: this.busy,
                onStart: (id: number): void => this.startFocus(id),
                onPause: (id: number): void => { this.updateData((r: PlannerRepository): Promise<void> =>
                  r.pauseFocus(id, Date.now()), ''); },
                onResume: (id: number): void => { this.updateData((r: PlannerRepository): Promise<void> =>
                  r.resumeFocus(id, Date.now()), ''); },
                onFinish: (id: number, remaining: number): void => { this.updateData((r: PlannerRepository): Promise<void> =>
                  r.finishFocus(id, Date.now(), remaining), remaining === 0 ? '专注已记录，任务已完成。' : '专注和剩余耗时已保存。'); } })
            } else {
              ReviewView({ snapshot: this.snapshot, nowMs: this.nowMs, busy: this.busy,
                onTask: (id: number): void => this.openTask(id),
                onSaveGoal: (minutes: number): void => {
                  this.updateData((r: PlannerRepository): Promise<void> => r.saveWeeklyGoal(minutes),
                    '每周学习目标已保存。');
                } })
            }
          }.width('100%').constraintSize({ maxWidth: 980 }).padding(16)
        }.width('100%').layoutWeight(1).align(Alignment.Top)
      }.height('100%').width('100%').backgroundColor($r('app.color.canvas'))
        .bindSheet($$this.taskSheetOpen, this.taskSheet(), {
          height: SheetSize.LARGE, showClose: false, dragBar: false,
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
      .bindSheet($$this.courseSheetOpen, this.courseSheet(), {
        height: SheetSize.LARGE, showClose: true, dragBar: false,
        onWillDismiss: (action: DismissSheetAction): void => {
          if (!this.busy) {
            action.dismiss();
          }
        }
      })
  }
}
