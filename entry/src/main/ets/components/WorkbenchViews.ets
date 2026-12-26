import type { ActiveFocus, Course, FocusSegment, FocusTimerSettings, PlannerSnapshot, ScheduledTask, Task } from '../model/PlannerModels';
import { DAY_MINUTES, MINUTE_MS, WEEK_MINUTES, formatDate, formatTime, startOfBeijingWeek } from '../logic/BeijingTime';
import { DEFAULT_POMODORO_MINUTES, DEFAULT_WEEKLY_GOAL_MINUTES, POMODORO_PRESETS, WEEKLY_GOAL_PRESETS, focusElapsedMs, pomodoroProgress,
  studyStreakDays, todaySummary, weeklyAnalytics, weeklyReview,
  weeklyReviewForWeek } from '../logic/Workbench';
import type { DailyStudyStat, PomodoroProgress, TaskStudyStat, TodaySummary, WeeklyAnalytics,
  WeeklyReview } from '../logic/Workbench';
import { ActionButton, ChoiceButton, PlannerField, SegmentedTabs, Ui, WeekSwitcher } from './PlannerControls';
import { courseColor } from './CourseTimetable';

function emptySnapshot(): PlannerSnapshot {
  return { courses: [], tasks: [], archivedTasks: [], availability: [], inputRevision: 0, planRevision: -1, planGeneration: 0,
    plan: null, activeFocus: null, focusSegments: [] };
}

@Styles function frostedSurface() {
  .width('100%').padding(Ui.pad).borderRadius(Ui.cardRadius).backgroundColor($r('app.color.glass_surface'))
  .backdropBlur(14)
  .border({ width: 1, color: $r('app.color.glass_border') })
  .shadow({ radius: 10, color: $r('app.color.shadow'), offsetX: 0, offsetY: 3 })
}

@Styles function heroSurface() {
  .width('100%').padding(Ui.pad).borderRadius(Ui.cardRadius)
  .linearGradient({ angle: 110, colors: [[$r('app.color.header'), 0], [$r('app.color.hero_end'), 1]] })
  .shadow({ radius: 12, color: $r('app.color.shadow'), offsetX: 0, offsetY: 4 })
}

function dateTime(minute: number): string {
  return formatDate(minute).substring(5) + ' ' + formatTime(minute);
}

function elapsedLabel(ms: number): string {
  if (ms > 0 && ms < 1000) {
    return '不到 1 秒';
  }
  const seconds = Math.max(0, Math.floor(ms / 1000));
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor(seconds / 60) % 60;
  if (hours > 0) {
    return hours + ' 小时 ' + minutes + ' 分钟';
  }
  return seconds < 60 ? seconds + ' 秒' : minutes + ' 分钟';
}

function timerLabel(ms: number): string {
  const seconds = Math.max(0, Math.floor(ms / 1000));
  return [Math.floor(seconds / 3600), Math.floor(seconds / 60) % 60, seconds % 60]
    .map((n: number): string => n < 10 ? '0' + n : String(n)).join(':');
}

function countdownLabel(ms: number): string {
  const seconds = Math.max(0, Math.ceil(ms / 1000));
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor(seconds / 60) % 60;
  const rest = seconds % 60;
  const pad = (n: number): string => n < 10 ? '0' + n : String(n);
  return hours > 0 ? pad(hours) + ':' + pad(minutes) + ':' + pad(rest) : pad(minutes) + ':' + pad(rest);
}

function parseGoalMinutes(text: string): number {
  const value = text.trim();
  if (!/^\d+$/.test(value)) {
    return NaN;
  }
  const minutes = Number(value);
  return minutes >= 30 && minutes <= 10080 ? minutes : NaN;
}

function dayMinutesLabel(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const minutes = Math.floor(ms / MINUTE_MS);
  return minutes > 0 ? String(minutes) : '<1';
}

function barHeight(ms: number, maxMs: number): number {
  if (ms <= 0 || maxMs <= 0) {
    return 4;
  }
  return Math.max(10, Math.round((ms / maxMs) * 104));
}

function goalPresetLabel(minutes: number): string {
  return minutes % 60 === 0 ? (minutes / 60) + ' 小时' : minutes + ' 分钟';
}

function taskKey(t: Task): string {
  return t.id + '/' + t.name + '/' + t.deadline + '/' + t.durationMinutes + '/' + t.remainingMinutes + '/' + t.completedAt;
}

interface TaskPreview { task: Task; dueSoon: boolean; unplanned: boolean; unplannedMinutes: number; }
interface TodayContent { data: TodaySummary; review: WeeklyReview; streak: number; }
interface ReviewContent { weekStart: number; data: WeeklyReview; analytics: WeeklyAnalytics; streak: number; }
interface DialContent { progress: number; complete: boolean; time: string; status: string; detail: string; }
interface FocusContent { focus: ActiveFocus; elapsedMs: number; pomodoro: PomodoroProgress; }

@Component
export struct TodayView {
  @Prop snapshot: PlannerSnapshot = emptySnapshot();
  @Prop nowMs: number = 0;
  @Prop busy: boolean = false;
  onSelectFocus: (taskId: number) => void = (): void => {};
  onPlan: () => void = (): void => {};
  onNewTask: () => void = (): void => {};
  onOpenFocus: () => void = (): void => {};
  onReview: () => void = (): void => {};
  onCourses: () => void = (): void => {};
  onCourse: (course: Course) => void = (_course: Course): void => {};
  @State private wide: boolean = false;
  onTask: (taskId: number) => void = (): void => {};

  @Builder
  private agendaRow(item: ScheduledTask) {
    Row({ space: Ui.gap }) {
      Column({ space: 3 }) {
        Text(formatTime(item.start)).fontSize(Ui.body).fontWeight(FontWeight.Bold).fontColor($r('app.color.accent'))
        Text(formatTime(item.end)).fontSize(Ui.caption).fontColor($r('app.color.muted'))
      }.alignItems(HorizontalAlign.Start)
      Column({ space: 4 }) {
        Text(item.name).fontSize(Ui.body).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        Text((item.end - item.start) + ' 分钟' + (item.locked ? ' · 已锁定' : ''))
          .fontSize(Ui.caption).fontColor($r('app.color.muted'))
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Button(this.snapshot.activeFocus?.taskId === item.taskId ? '查看' : '专注', { type: ButtonType.Normal })
        .fontSize(14).fontColor($r('app.color.accent')).backgroundColor($r('app.color.accent_soft'))
        .borderRadius(Ui.controlRadius).constraintSize({ minHeight: Ui.touch }).accessibilityText('专注：' + item.name)
        .enabled(!this.busy && (this.snapshot.activeFocus === null || this.snapshot.activeFocus.taskId === item.taskId))
        .onClick((): void => this.onSelectFocus(item.taskId))
    }.width('100%').padding({ top: 6, bottom: 6 })
  }

  // One row per task even when a deadline and a gap in the plan coincide.
  private recentTasks(data: TodaySummary): TaskPreview[] {
    const urgent = new Set<number>(data.upcoming.map((item: Task): number => item.id));
    const unplanned = new Set<number>(data.unscheduled.map((item: Task): number => item.id));
    const other = data.unscheduled.filter((item: Task): boolean => !urgent.has(item.id));
    const result: TaskPreview[] = [];
    for (const item of data.upcoming.concat(other)) {
      result.push({ task: item, dueSoon: urgent.has(item.id), unplanned: unplanned.has(item.id),
        unplannedMinutes: data.unscheduledMinutes.get(item.id) ?? 0 });
    }
    return result;
  }

  @Builder
  private taskRow(item: TaskPreview) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Column({ space: 4 }) {
          Text(item.task.name).fontSize(Ui.body).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text(formatDate(item.task.deadline) + ' 截止' + (item.dueSoon ? ' · 48 小时内' : ''))
            .fontSize(Ui.caption).fontColor(item.dueSoon ? $r('app.color.warning') : $r('app.color.muted'))
          if (item.unplanned) {
            Text(item.unplannedMinutes > 0 ? '本周有 ' + item.unplannedMinutes + ' 分钟未安排' : '本周未安排')
              .fontSize(Ui.caption).fontColor($r('app.color.muted'))
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Image($r('app.media.ui_next')).width(16).height(16).fillColor($r('app.color.muted')).accessibilityLevel('no')
      }.width('100%').padding({ top: 7, bottom: 7 })
    }.width('100%').padding(0).constraintSize({ minHeight: 48 })
    .borderRadius(Ui.controlRadius).backgroundColor(Color.Transparent).enabled(!this.busy)
    .onClick((): void => this.onTask(item.task.id))
  }

  private weekday(): string {
    const minute = Math.floor(this.nowMs / MINUTE_MS);
    const day = Math.floor((minute - startOfBeijingWeek(minute)) / DAY_MINUTES);
    return ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'][day];
  }

  private seconds(): string {
    const second = new Date(this.nowMs).getUTCSeconds();
    return second < 10 ? '0' + second : String(second);
  }

  private courseStatus(course: Course): string {
    const minute = Math.floor(this.nowMs / MINUTE_MS);
    return minute < course.start ? '未开始' : minute < course.end ? '进行中' : '已结束';
  }

  @Builder
  private courseRow(course: Course) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: Ui.gap }) {
        Row().width(5).height(48).borderRadius(3).backgroundColor(courseColor(course.colorIndex))
        Column({ space: 4 }) {
          Text(formatTime(course.start) + ' – ' + formatTime(course.end))
            .fontSize(Ui.caption).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
          Text(course.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          if ((course.teacher ?? '') !== '' || course.location !== '') {
            Text([course.teacher ?? '', course.location].filter((s: string): boolean => s !== '').join(' · '))
              .fontSize(Ui.caption).fontColor($r('app.color.muted'))
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Text(this.courseStatus(course)).fontSize(12).fontWeight(FontWeight.Medium)
          .fontColor(this.courseStatus(course) === '进行中' ? $r('app.color.success') : $r('app.color.muted'))
          .padding({ left: 8, right: 8, top: 5, bottom: 5 }).borderRadius(9)
          .backgroundColor(this.courseStatus(course) === '进行中' ? $r('app.color.scheduled_surface') :
            $r('app.color.field'))
      }.width('100%').padding({ top: 7, bottom: 7 })
    }.width('100%').padding(0).borderRadius(Ui.controlRadius).backgroundColor(Color.Transparent)
      .accessibilityText(course.name + '，' + formatTime(course.start) + '至' + formatTime(course.end) +
        '，' + (course.teacher ?? '') + ' ' + course.location + '，' + this.courseStatus(course) + '，查看课程')
      .enabled(!this.busy).onClick((): void => this.onCourse(course))
  }

  @Builder
  private sectionHeader(icon: Resource, title: string, link: string, action: () => void) {
    Row({ space: 8 }) {
      Image(icon).width(19).height(19).fillColor($r('app.color.accent')).accessibilityLevel('no')
      Text(title).fontSize(Ui.title).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).layoutWeight(1)
      Button({ type: ButtonType.Normal }) {
        Row({ space: 2 }) {
          Text(link).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
          Image($r('app.media.ui_next')).width(15).height(15).fillColor($r('app.color.accent')).accessibilityLevel('no')
        }
      }.padding({ left: 4, right: 2 }).constraintSize({ minHeight: Ui.touch }).borderRadius(Ui.controlRadius)
        .fontColor($r('app.color.accent')).backgroundColor(Color.Transparent).enabled(!this.busy).onClick(action)
    }.width('100%')
  }

  @Builder
  private todayCourses($$: TodayContent) {
    Column({ space: 4 }) {
      this.sectionHeader($r('app.media.ui_course'), '今日课程', '周课表', this.onCourses)
      if ($$.data.courses.length === 0) {
        Text('今天没有课程').fontSize(14).fontColor($r('app.color.muted')).padding({ bottom: 5 })
      }
      ForEach($$.data.courses, (course: Course) => { this.courseRow(course) },
        (course: Course): string => course.id + '/' + course.name + '/' + course.start + '/' + course.end +
          '/' + course.teacher + '/' + course.location + '/' + course.colorIndex)
    }.alignItems(HorizontalAlign.Start).frostedSurface().padding({ left: Ui.pad, right: Ui.pad, top: 8, bottom: 12 })
  }

  @Builder
  private overview($$: TodayContent) {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Text(formatDate(Math.floor(this.nowMs / MINUTE_MS)) + '  ' + this.weekday())
          .fontSize(14).fontColor($r('app.color.header_hint')).layoutWeight(1)
        Text('今日 ' + ($$.data.courses.length + $$.data.scheduled.length) + ' 项安排')
          .fontSize(Ui.caption).fontColor($r('app.color.header_hint'))
      }.width('100%')
      Row({ space: 10 }) {
        Row({ space: 5 }) {
          Text(formatTime(Math.floor(this.nowMs / MINUTE_MS))).maxFontSize(this.wide ? 62 : 52)
            .minFontSize(24).fontWeight(FontWeight.Bold).fontColor($r('app.color.header_ink')).maxLines(1)
            .flexShrink(1).fontFeature('"tnum" 1')
          Text(this.seconds()).fontFeature('"tnum" 1').fontSize(19).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.header_hint')).margin({ bottom: 6 })
        }.layoutWeight(1).alignItems(VerticalAlign.Bottom).accessibilityGroup(true)
          .accessibilityText('当前时间 ' + formatTime(Math.floor(this.nowMs / MINUTE_MS)))
        Button({ type: ButtonType.Normal }) {
          Row({ space: 5 }) {
            Image($r('app.media.ui_focus')).width(17).height(17).fillColor($r('app.color.header_ink'))
              .accessibilityLevel('no')
            Text(this.snapshot.activeFocus === null ? '开始专注' : this.snapshot.activeFocus.paused ?
              '已暂停' : '专注中').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.header_ink'))
          }.padding({ top: 8, bottom: 8, left: 10, right: 10 })
        }.padding(0).constraintSize({ minHeight: Ui.touch }).backgroundColor($r('app.color.sidebar_selected'))
          .borderRadius(Ui.controlRadius).border({ width: 1, color: $r('app.color.sidebar_line'), radius: Ui.controlRadius })
          .enabled(!this.busy).onClick(this.onOpenFocus)
      }.width('100%')
    }.heroSurface()
  }

  @Builder
  private agenda($$: TodayContent) {
    Column({ space: 4 }) {
      this.sectionHeader($r('app.media.ui_plan'), '学习安排',
        $$.data.stale ? '更新计划' : $$.data.hasWeekPlan ? '周计划' : '安排本周', this.onPlan)
      if ($$.data.stale) {
        Text('计划待调整').fontSize(Ui.caption).fontColor($r('app.color.warning'))
          .padding({ left: 9, right: 9, top: 5, bottom: 5 }).borderRadius(9)
          .backgroundColor($r('app.color.warning_surface'))
      }
      if ($$.data.scheduled.length === 0) {
        Text('今天没有已确认的学习安排').fontSize(14).fontColor($r('app.color.muted')).padding({ bottom: 5 })
      }
      ForEach($$.data.scheduled, (item: ScheduledTask) => { this.agendaRow(item) },
        (item: ScheduledTask): string => item.taskId + '/' + item.name + '/' + item.start + '/' + item.end +
          '/' + item.locked)
    }.alignItems(HorizontalAlign.Start).frostedSurface().padding({ left: Ui.pad, right: Ui.pad, top: 8, bottom: 12 })
  }

  @Builder
  private recentCard($$: TodayContent) {
    Column({ space: 6 }) {
      this.sectionHeader($r('app.media.ui_task'), '近期任务', '新增任务', this.onNewTask)
      if ($$.data.upcoming.length === 0 && $$.data.unscheduled.length === 0) {
        Text('未来 48 小时没有到期任务').fontSize(14).fontColor($r('app.color.muted')).padding({ bottom: 5 })
      }
      ForEach(this.recentTasks($$.data), (item: TaskPreview) => {
        this.taskRow(item)
      }, (item: TaskPreview): string => taskKey(item.task) + '/' + item.dueSoon + '/' + item.unplanned +
        '/' + item.unplannedMinutes)
    }.alignItems(HorizontalAlign.Start).frostedSurface().padding({ left: Ui.pad, right: Ui.pad, top: 8, bottom: 12 })
  }

  @Builder
  private progressCard($$: TodayContent) {
    Column({ space: 8 }) {
      this.sectionHeader($r('app.media.ui_review'), '本周进展', '查看复盘', this.onReview)
      Row({ space: 8 }) {
        Text(($$.review.totalMs > 0 && $$.review.totalMs < MINUTE_MS ? '<1' : String(Math.floor($$.review.totalMs / MINUTE_MS))) + ' / ' +
          (this.snapshot.weeklyGoalMinutes ?? DEFAULT_WEEKLY_GOAL_MINUTES) + ' 分钟')
          .fontSize(Ui.body).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink')).layoutWeight(1)
        Text('连续 ' + $$.streak + ' 天').fontSize(Ui.caption).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.success'))
      }.width('100%')
      Progress({ value: Math.min($$.review.totalMs / MINUTE_MS,
        this.snapshot.weeklyGoalMinutes ?? DEFAULT_WEEKLY_GOAL_MINUTES),
        total: this.snapshot.weeklyGoalMinutes ?? DEFAULT_WEEKLY_GOAL_MINUTES, type: ProgressType.Linear })
        .width('100%').color($r('app.color.accent')).backgroundColor($r('app.color.field')).style({ strokeWidth: 7 })
      Text('已完成 ' + $$.review.completed.length + ' 项 · 超期完成 ' + $$.review.lateCompleted.length +
        ' 项 · 到期未完成 ' + $$.review.overdue.length + ' 项').fontSize(Ui.caption).fontColor($r('app.color.muted'))
    }.alignItems(HorizontalAlign.Start).frostedSurface().padding({ left: Ui.pad, right: Ui.pad, top: 8, bottom: Ui.pad })
  }

  @Builder
  private content($$: TodayContent) {
    Column({ space: Ui.gap }) {
      this.overview({ data: $$.data, review: $$.review, streak: $$.streak })
      if (this.wide) {
        Row({ space: Ui.gap }) {
          Column({ space: Ui.gap }) {
            this.todayCourses({ data: $$.data, review: $$.review, streak: $$.streak })
            this.agenda({ data: $$.data, review: $$.review, streak: $$.streak })
          }.layoutWeight(1.15)
          Column({ space: Ui.gap }) {
            this.recentCard({ data: $$.data, review: $$.review, streak: $$.streak })
            this.progressCard({ data: $$.data, review: $$.review, streak: $$.streak })
          }.layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top)
      } else {
        this.todayCourses({ data: $$.data, review: $$.review, streak: $$.streak })
        this.agenda({ data: $$.data, review: $$.review, streak: $$.streak })
        this.recentCard({ data: $$.data, review: $$.review, streak: $$.streak })
        this.progressCard({ data: $$.data, review: $$.review, streak: $$.streak })
      }
    }.width('100%')
  }

  build() {
    Column() {
      this.content({
        data: todaySummary(this.snapshot, this.nowMs),
        review: weeklyReview(this.snapshot, this.nowMs),
        streak: studyStreakDays(this.snapshot.focusSegments, this.nowMs)
      })
    }.width('100%').onAreaChange((_old: Area, area: Area): void => { this.wide = Number(area.width) >= 620; })
  }
}

@Component
export struct FocusView {
  @Prop snapshot: PlannerSnapshot = emptySnapshot();
  @Prop nowMs: number = 0;
  @Prop busy: boolean = false;
  @Prop selectedTaskId: number = 0;
  @Prop settings: FocusTimerSettings = { pomodoroMode: true, pomodoroMinutes: DEFAULT_POMODORO_MINUTES };
  onSelectTask: (taskId: number) => void = (): void => {};
  onChangeTimer: (settings: FocusTimerSettings) => void = (): void => {};
  onNextRound: (sessionId: number) => void = (): void => {};
  onStart: (taskId: number) => void = (): void => {};
  onPause: (sessionId: number) => void = (): void => {};
  onResume: (sessionId: number) => void = (): void => {};
  onClear: (sessionId: number) => void = (): void => {};
  onNewTask: () => void = (): void => {};
  @State private widthVp: number = 340;
  @State private wide: boolean = false;

  private taskName(taskId: number): string {
    const task = this.snapshot.tasks.find((item: Task): boolean => item.id === taskId);
    return task?.name ?? '学习任务';
  }

  private pending(): Task[] {
    return this.snapshot.tasks.filter((task: Task): boolean => task.completedAt === undefined || task.completedAt === null);
  }

  private elapsed(focus: ActiveFocus): number {
    // Paused segments already carry their exact stop time; the last UI tick may be a second earlier.
    return focusElapsedMs(this.snapshot.focusSegments, focus.id, focus.paused ? Number.MAX_SAFE_INTEGER : this.nowMs);
  }

  private selectedTask(): Task | undefined {
    return this.pending().find((task: Task): boolean => task.id === this.selectedTaskId);
  }

  private timer(): FocusTimerSettings {
    return this.snapshot.activeFocus ?? this.settings;
  }

  private timerLocked(): boolean {
    return this.busy || this.snapshot.activeFocus?.paused === false;
  }

  private pomodoroState(focus: ActiveFocus): PomodoroProgress {
    return pomodoroProgress(this.elapsed(focus), focus.pomodoroMinutes, focus.roundBaseMs);
  }

  @Builder
  private modeSelector() {
    SegmentedTabs({ labels: ['番茄钟', '自由计时'], selectedIndex: this.timer().pomodoroMode ? 0 : 1,
      locked: this.timerLocked(),
      onSelect: (index: number): void => {
        if (!this.timerLocked()) {
          this.onChangeTimer({ pomodoroMode: index === 0, pomodoroMinutes: this.timer().pomodoroMinutes });
        }
      } }).constraintSize({ maxWidth: 330 })
  }

  @Builder
  private presets() {
    SegmentedTabs({ labels: POMODORO_PRESETS.map((minutes: number): string => minutes + ' 分钟'), compact: true,
      selectedIndex: POMODORO_PRESETS.indexOf(this.timer().pomodoroMinutes), locked: this.timerLocked(),
      onSelect: (index: number): void => {
        if (!this.timerLocked()) {
          this.onChangeTimer({ pomodoroMode: true, pomodoroMinutes: POMODORO_PRESETS[index] });
        }
      } }).constraintSize({ maxWidth: 330 })
  }

  private activeStatusText(focus: ActiveFocus, pomodoro: PomodoroProgress): string {
    if (!this.timer().pomodoroMode) {
      return focus.paused ? '已暂停' : '自由专注中';
    }
    if (pomodoro.completed) {
      return '本轮番茄已完成';
    }
    return (focus.paused ? '已暂停 · ' : '专注中 · ') + '第 ' + focus.roundIndex + ' 轮';
  }

  private ringProgress(pomodoro: PomodoroProgress, elapsedMs: number): number {
    if (this.timer().pomodoroMode) {
      return pomodoro.ratio * 100;
    }
    const cycleMs = 60 * MINUTE_MS;
    return ((elapsedMs % cycleMs) / cycleMs) * 100;
  }

  // Limit the dial to the available column on split screens as well as small phones.
  private diameter(): number {
    const panel = this.wide && !this.snapshot.activeFocus ? (this.widthVp - Ui.gap) / 2 : this.widthVp;
    const limit = this.snapshot.activeFocus ? (this.wide ? 304 : 252) : (this.wide ? 242 : 194);
    return Math.max(1, Math.min(limit, panel - 2 * Ui.pad - 8));
  }

  @Builder
  private dial($$: DialContent) {
    Stack({ alignContent: Alignment.Center }) {
      Progress({ value: $$.progress, total: 100, type: ProgressType.Ring })
        .width('100%').height('100%')
        .color($$.complete ? $r('app.color.success') : $r('app.color.accent'))
        .backgroundColor($r('app.color.line')).style({ strokeWidth: this.wide ? 11 : 9 })
        .accessibilityLevel('no')
      Column({ space: 6 }) {
        Text($$.status).fontSize(Ui.caption).fontWeight(FontWeight.Medium)
          .fontColor($$.complete ? $r('app.color.success') : $r('app.color.muted')).textAlign(TextAlign.Center)
        Text($$.time).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          .maxFontSize(this.timer().pomodoroMode ? 52 : 40).minFontSize(16).maxLines(1)
          .width('100%').textAlign(TextAlign.Center).fontFeature('"tnum" 1')
        if ($$.detail !== '') {
          Text($$.detail).fontSize(Ui.caption).fontColor($r('app.color.muted')).textAlign(TextAlign.Center)
        }
      }.width('78%').alignItems(HorizontalAlign.Center)
    }.width(this.diameter()).height(this.diameter()).accessibilityGroup(true)
      .accessibilityText($$.status + '，' + (this.timer().pomodoroMode ? '番茄钟剩余 ' : '已学习 ') + $$.time + '，' + $$.detail)
  }

  @Builder
  private active($$: FocusContent) {
    Column({ space: 18 }) {
      this.modeSelector()
      Column({ space: 4 }) {
        Text(this.taskName($$.focus.taskId)).fontSize(Ui.title).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink')).textAlign(TextAlign.Center)
        Text('预计 ' + $$.focus.initialRemaining + ' 分钟').fontSize(Ui.caption).fontColor($r('app.color.muted'))
      }.width('100%')
      this.dial({ progress: this.ringProgress($$.pomodoro, $$.elapsedMs),
        complete: this.timer().pomodoroMode && $$.pomodoro.completed,
        time: this.timer().pomodoroMode ? countdownLabel($$.pomodoro.remainingMs) : timerLabel($$.elapsedMs),
        status: this.activeStatusText($$.focus, $$.pomodoro),
        detail: this.timer().pomodoroMode ? '已专注 ' + elapsedLabel($$.elapsedMs) : '' })
      if (this.timer().pomodoroMode) {
        this.presets()
        if (!$$.focus.paused) {
          Text('暂停后可切换时长').fontSize(Ui.caption).fontColor($r('app.color.muted'))
        }
      }
      Column({ space: 8 }) {
        if (this.timer().pomodoroMode && $$.pomodoro.completed) {
          ChoiceButton({ label: '再来一轮 · ' + this.timer().pomodoroMinutes + ' 分钟', primary: true, locked: this.busy,
            onTap: (): void => this.onNextRound($$.focus.id) })
        }
        Row({ space: 10 }) {
          ChoiceButton({ label: $$.focus.paused ? '继续专注' : '暂停专注',
            primary: !(this.timer().pomodoroMode && $$.pomodoro.completed), locked: this.busy, onTap: (): void => {
              if ($$.focus.paused) { this.onResume($$.focus.id); } else { this.onPause($$.focus.id); }
            } }).layoutWeight(1)
          ChoiceButton({ label: '清空', locked: this.busy,
            onTap: (): void => this.onClear($$.focus.id) }).layoutWeight(1)
        }.width('100%')
      }.width('100%').constraintSize({ maxWidth: 330 })
    }.alignItems(HorizontalAlign.Center).frostedSurface()
  }

  @Builder
  private readyDial() {
    Column({ space: 16 }) {
      this.modeSelector()
      Text(this.selectedTask()?.name ?? '请先选择学习任务').fontSize(Ui.body).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink')).textAlign(TextAlign.Center)
      this.dial({ progress: 0, complete: false,
        time: this.timer().pomodoroMode ? countdownLabel(this.timer().pomodoroMinutes * MINUTE_MS) : timerLabel(0),
        status: '未开始', detail: '' })
      if (this.timer().pomodoroMode) {
        this.presets()
      }
      Column() {
        ChoiceButton({ label: '开始', primary: true, locked: this.busy || this.selectedTask() === undefined,
          onTap: (): void => {
            const selected = this.selectedTask();
            if (selected !== undefined) {
              this.onStart(selected.id);
            }
          } })
      }.width('100%').constraintSize({ maxWidth: 220 })
    }.alignItems(HorizontalAlign.Center).frostedSurface()
  }

  @Builder
  private taskList() {
    Column({ space: Ui.gap }) {
      Text('选择学习任务').fontSize(Ui.title).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      if (this.pending().length === 0) {
        Text('暂无待完成任务').fontSize(14).fontColor($r('app.color.muted'))
        ActionButton({ label: '新增任务', showIcon: true, locked: this.busy, onTap: this.onNewTask })
      }
      ForEach(this.pending(), (task: Task, index: number) => {
        if (index > 0) {
          Divider().color($r('app.color.line'))
        }
        Row({ space: 10 }) {
          Column({ space: 4 }) {
            Text(task.name).fontSize(Ui.body).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
            Text(formatDate(task.deadline) + ' 截止').fontSize(Ui.caption).fontColor($r('app.color.muted'))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Button(this.selectedTaskId === task.id ? '已选' : '选择', { type: ButtonType.Normal })
            .fontSize(14).fontWeight(FontWeight.Medium)
            .borderRadius(Ui.controlRadius).constraintSize({ minHeight: Ui.touch })
            .backgroundColor(this.selectedTaskId === task.id ? $r('app.color.accent_soft') : $r('app.color.field'))
            .fontColor($r('app.color.accent'))
            .accessibilityText((this.selectedTaskId === task.id ? '已选择，' : '选择，') + task.name)
            .enabled(!this.busy).onClick((): void => this.onSelectTask(task.id))
        }.width('100%')
      }, taskKey)
    }.alignItems(HorizontalAlign.Start).frostedSurface()
  }

  build() {
    Column({ space: Ui.gap }) {
      if (this.snapshot.activeFocus !== null) {
        this.active({
          focus: this.snapshot.activeFocus,
          elapsedMs: this.elapsed(this.snapshot.activeFocus),
          pomodoro: this.pomodoroState(this.snapshot.activeFocus)
        })
      } else if (this.wide) {
        Row({ space: Ui.gap }) {
          Column() { this.readyDial() }.layoutWeight(1)
          Column() { this.taskList() }.layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top)
      } else {
        this.readyDial()
        this.taskList()
      }
    }.width('100%').onAreaChange((_old: Area, area: Area): void => {
      const width = Number(area.width);
      if (width > 0 && this.widthVp !== width) {
        this.widthVp = width;
        this.wide = width >= 640;
      }
    })
  }
}

enum ReviewGroup { None, Completed, Time, Late, Overdue }

interface ReviewMetric { title: string; value: string; group: ReviewGroup; }
interface ReviewTasks { items: Task[]; }
interface ReviewSegments { items: FocusSegment[]; emptyText: string; }

@Component
export struct ReviewView {
  @Prop snapshot: PlannerSnapshot = emptySnapshot();
  @Prop nowMs: number = 0;
  @Prop busy: boolean = false;
  onTask: (taskId: number) => void = (): void => {};
  onSaveGoal: (minutes: number) => void = (_minutes: number): void => {};
  @State private wide: boolean = false;
  @State private openGroup: ReviewGroup = ReviewGroup.None;
  @State private weekOffset: number = 0;
  @State private editingGoal: boolean = false;
  @State private goalInput: string = '';
  @State private goalError: string = '';
  @State private openDay: number = -1;

  private selectedWeekStart(): number {
    return startOfBeijingWeek(Math.floor(this.nowMs / MINUTE_MS)) + this.weekOffset * WEEK_MINUTES;
  }

  private moveReviewWeek(delta: number): void {
    const next = Math.min(0, this.weekOffset + delta);
    if (next !== this.weekOffset) {
      this.weekOffset = next;
      this.openDay = -1;
      this.openGroup = ReviewGroup.None;
    }
  }

  private goalMinutes(): number {
    return this.snapshot.weeklyGoalMinutes ?? DEFAULT_WEEKLY_GOAL_MINUTES;
  }

  private goalPercent(totalMs: number): number {
    return Math.min(100, Math.floor((totalMs * 100) / (this.goalMinutes() * MINUTE_MS)));
  }

  private openGoalEditor(): void {
    this.goalInput = String(this.goalMinutes());
    this.goalError = '';
    this.editingGoal = true;
  }

  private submitGoal(): void {
    const minutes = parseGoalMinutes(this.goalInput);
    if (!Number.isFinite(minutes)) {
      this.goalError = '请输入 30～10080 的整数分钟（例如 300）。';
      return;
    }
    this.editingGoal = false;
    this.goalError = '';
    this.onSaveGoal(minutes);
  }

  private liveTask(id: number): boolean {
    return this.snapshot.tasks.some((task: Task): boolean => task.id === id);
  }

  private segmentName(id: number): string {
    const live = this.snapshot.tasks.find((task: Task): boolean => task.id === id);
    const archived = this.snapshot.archivedTasks.find((task: Task): boolean => task.id === id);
    return live?.name ?? archived?.name ?? '已删除的任务';
  }

  @Builder
  private summaryButton($$: ReviewMetric) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Text($$.title).fontSize(Ui.body).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          .layoutWeight(1).textAlign(TextAlign.Start)
        Text($$.value).fontSize(16).fontWeight(FontWeight.Bold)
          .fontColor($$.group === ReviewGroup.Overdue || $$.group === ReviewGroup.Late ?
            $r('app.color.warning') : $r('app.color.accent'))
        Image($r('app.media.ui_next')).width(16).height(16).fillColor($r('app.color.muted'))
          .rotate({ angle: this.openGroup === $$.group ? 90 : 0 }).accessibilityLevel('no')
      }.width('100%').padding({ top: 10, bottom: 10, left: 6, right: 6 })
    }.constraintSize({ minHeight: 48 }).padding(0).width('100%')
      .accessibilityText($$.title + '，' + $$.value + (this.openGroup === $$.group ? '，收起' : '，展开'))
      .backgroundColor(this.openGroup === $$.group ? $r('app.color.accent_soft') : Color.Transparent)
      .borderRadius(Ui.controlRadius).enabled(!this.busy).onClick((): void => {
        this.openGroup = this.openGroup === $$.group ? ReviewGroup.None : $$.group;
      })
  }

  @Builder
  private taskDetails($$: ReviewTasks) {
    if ($$.items.length === 0) {
      Text('该周没有符合条件的任务。').fontSize(14).fontColor($r('app.color.muted'))
    }
    ForEach($$.items, (task: Task) => {
      Row({ space: 8 }) {
        Column({ space: 4 }) {
          Text(task.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text(formatDate(task.deadline) + ' 截止' + (task.completedAt != null ?
            ' · ' + dateTime(Math.floor(task.completedAt / MINUTE_MS)) + ' 完成' : ''))
            .fontSize(14).fontColor($r('app.color.muted'))
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        if (this.liveTask(task.id)) {
          ActionButton({ label: '查看', hint: '查看任务：' + task.name, locked: this.busy,
            onTap: (): void => this.onTask(task.id) })
        }
      }.width('100%').padding(6)
    }, taskKey)
  }

  @Builder
  private segmentDetails($$: ReviewSegments) {
    if ($$.items.length === 0) {
      Text($$.emptyText).fontSize(14).fontColor($r('app.color.muted'))
    }
    ForEach($$.items, (segment: FocusSegment) => {
      Column({ space: 4 }) {
        Text(this.segmentName(segment.taskId)).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        Text(dateTime(Math.floor(segment.startMs / MINUTE_MS)) + ' 至 ' +
          dateTime(Math.floor((segment.endMs ?? this.nowMs) / MINUTE_MS)) + ' · ' +
          elapsedLabel((segment.endMs ?? this.nowMs) - segment.startMs))
          .fontSize(14).fontColor($r('app.color.muted'))
      }.alignItems(HorizontalAlign.Start).width('100%').padding(6)
    }, (segment: FocusSegment): string => segment.sessionId + '/' + segment.startMs + '/' + segment.endMs +
      '/' + this.segmentName(segment.taskId))
  }

  @Builder
  private goalAndStreakCard($$: ReviewContent) {
    Column({ space: Ui.gap }) {
      Column({ space: 10 }) {
        Row({ space: Ui.gap }) {
          Column({ space: 5 }) {
            Text(this.weekOffset === 0 ? '本周学习时长' : '该周学习时长')
              .fontSize(Ui.caption).fontColor($r('app.color.header_hint'))
            Text(elapsedLabel($$.data.totalMs)).fontSize(26).fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.header_ink')).maxLines(1).minFontSize(15).maxFontSize(26)
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Column({ space: 5 }) {
            Text('当前连续打卡').fontSize(Ui.caption).fontColor($r('app.color.header_hint'))
            Text($$.streak + ' 天').fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.header_ink'))
          }.alignItems(HorizontalAlign.End)
        }.width('100%')
        Progress({ value: this.goalPercent($$.data.totalMs), total: 100, type: ProgressType.Linear })
          .width('100%').color($r('app.color.header_ink')).backgroundColor($r('app.color.sidebar_line'))
          .style({ strokeWidth: 7 })
        Row({ space: 8 }) {
          Text('周目标 ' + this.goalMinutes() + ' 分钟 · ' +
            (this.goalPercent($$.data.totalMs) >= 100 ? '已达成' : $$.data.totalMs > 0 &&
              this.goalPercent($$.data.totalMs) === 0 ? '<1%' : this.goalPercent($$.data.totalMs) + '%'))
            .fontSize(Ui.caption).fontColor($r('app.color.header_hint')).layoutWeight(1)
          Button(this.editingGoal ? '收起' : '调整目标', { type: ButtonType.Normal })
            .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.header_ink'))
            .padding({ left: 12, right: 12 }).constraintSize({ minHeight: Ui.touch }).borderRadius(Ui.controlRadius)
            .backgroundColor($r('app.color.sidebar_selected')).border({ width: 1, color: $r('app.color.sidebar_line'), radius: Ui.controlRadius })
            .enabled(!this.busy).onClick((): void => {
              if (this.editingGoal) { this.editingGoal = false; } else { this.openGoalEditor(); }
            })
        }.width('100%')
      }.heroSurface()
      if (this.editingGoal) {
        Column({ space: Ui.gap }) {
          SegmentedTabs({ labels: WEEKLY_GOAL_PRESETS.map((minutes: number): string => goalPresetLabel(minutes)),
            selectedIndex: WEEKLY_GOAL_PRESETS.indexOf(Number(this.goalInput)), compact: true, locked: this.busy,
            onSelect: (index: number): void => {
              this.goalInput = String(WEEKLY_GOAL_PRESETS[index]);
              this.goalError = '';
            } })
          PlannerField({ label: '自定义每周目标（分钟）', value: this.goalInput, hint: '30～10080，默认 300',
            error: this.goalError, numeric: true, locked: this.busy,
            onValueChange: (value: string): void => { this.goalInput = value; this.goalError = ''; } })
          Row({ space: 10 }) {
            ChoiceButton({ label: '取消', locked: this.busy,
              onTap: (): void => { this.editingGoal = false; } }).layoutWeight(1)
            ChoiceButton({ label: '保存目标', primary: true, locked: this.busy,
              onTap: (): void => this.submitGoal() }).layoutWeight(1)
          }.width('100%')
        }.alignItems(HorizontalAlign.Start).frostedSurface()
      }
    }.width('100%')
  }

  @Builder
  private dailyChartCard($$: ReviewContent) {
    Column({ space: Ui.gap }) {
      Row({ space: 8 }) {
        Text('每日学习趋势').fontSize(Ui.title).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink')).layoutWeight(1)
        Text('分钟').fontSize(Ui.caption).fontColor($r('app.color.muted'))
      }.width('100%')
      Row({ space: 3 }) {
        ForEach($$.analytics.days, (day: DailyStudyStat, index: number) => {
          Column({ space: 6 }) {
            Text(dayMinutesLabel(day.totalMs)).minFontSize(10).maxFontSize(12).width('100%')
              .fontColor(day.isToday ? $r('app.color.accent') : $r('app.color.muted'))
              .maxLines(1).height(18).textAlign(TextAlign.Center)
            Row().width('55%').constraintSize({ maxWidth: 32 }).height(barHeight(day.totalMs, $$.analytics.maxDayMs))
              .borderRadius(6)
              .backgroundColor(day.totalMs <= 0 ? $r('app.color.line') :
                (day.isToday || this.openDay === index ? $r('app.color.accent') : $r('app.color.task_accent_0')))
            Text(day.label).fontSize(Ui.caption)
              .fontWeight(day.isToday || this.openDay === index ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(day.isToday ? $r('app.color.accent') : $r('app.color.muted'))
          }.layoutWeight(1).height($$.data.totalMs > 0 ? 168 : 70).justifyContent(FlexAlign.End)
            .alignItems(HorizontalAlign.Center).padding({ bottom: 7 }).borderRadius(10)
            .backgroundColor(this.openDay === index ? $r('app.color.accent_soft') : Color.Transparent)
            .accessibilityGroup(true)
            .accessibilityText('周' + day.label + '学习 ' + elapsedLabel(day.totalMs) +
              (this.openDay === index ? '，收起明细' : '，展开明细'))
            .onClick((): void => { this.openDay = this.openDay === index ? -1 : index; })
        }, (day: DailyStudyStat): string => day.date + '/' + day.totalMs + '/' + day.isToday + '/' + $$.analytics.maxDayMs)
      }.width('100%').alignItems(VerticalAlign.Bottom)
      if (this.openDay >= 0 && this.openDay < $$.analytics.days.length) {
        Divider().color($r('app.color.line'))
        Text(formatDate($$.analytics.days[this.openDay].date) + ' · 专注明细')
          .fontSize(Ui.body).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        this.segmentDetails({ items: $$.analytics.days[this.openDay].segments, emptyText: '当天没有专注记录' })
      } else {
        Text($$.data.totalMs === 0 ? '该周暂无专注记录' : '轻触柱形查看当天明细')
          .fontSize(Ui.caption).fontColor($r('app.color.muted'))
      }
    }.alignItems(HorizontalAlign.Start).frostedSurface()
  }

  @Builder
  private taskAnalyticsCard($$: ReviewContent) {
    Column({ space: Ui.gap }) {
      Text('任务完成情况').fontSize(Ui.title).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      if ($$.analytics.dueTotal === 0) {
        Text(this.weekOffset === 0 ? '本周暂无已到期或提前完成的任务' : '该周没有到期任务').fontSize(14).fontColor($r('app.color.muted'))
      } else {
        Row({ space: 8 }) {
          Text('按时完成 ' + $$.analytics.onTimeCompleted + ' / ' + $$.analytics.dueTotal + ' 项')
            .fontSize(14).fontColor($r('app.color.muted')).layoutWeight(1)
          Text(Math.round($$.analytics.onTimeRate * 100) + '%').fontSize(17).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.success'))
        }.width('100%')
        Progress({ value: $$.analytics.onTimeRate * 100, total: 100, type: ProgressType.Linear })
          .width('100%').color($r('app.color.success')).backgroundColor($r('app.color.field')).style({ strokeWidth: 7 })
      }
      if ($$.analytics.taskStats.length > 0) {
        Divider().color($r('app.color.line'))
        Text('学习时长分布').fontSize(Ui.body).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        ForEach($$.analytics.taskStats, (stat: TaskStudyStat) => {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              Text(stat.name).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
                .layoutWeight(1)
              Text(elapsedLabel(stat.totalMs) + ' · ' + Math.round(stat.ratio * 100) + '%')
                .fontSize(Ui.caption).fontColor($r('app.color.muted'))
            }.width('100%')
            Progress({ value: stat.ratio * 100, total: 100, type: ProgressType.Linear }).width('100%')
              .color($r('app.color.accent')).backgroundColor($r('app.color.field')).style({ strokeWidth: 6 })
          }.width('100%')
        }, (stat: TaskStudyStat): string => stat.taskId + '/' + stat.name + '/' + stat.totalMs + '/' + stat.ratio)
      }
    }.alignItems(HorizontalAlign.Start).frostedSurface()
  }

  @Builder
  private details($$: ReviewContent) {
    Column({ space: 4 }) {
      Text('复盘明细').fontSize(Ui.title).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        .margin({ bottom: 4 })
      this.summaryButton({
        title: this.weekOffset === 0 ? '本周完成的任务' : '该周完成的任务',
        value: $$.data.completed.length + ' 项',
        group: ReviewGroup.Completed
      })
      if (this.openGroup === ReviewGroup.Completed) {
        this.taskDetails({ items: $$.data.completed })
      }
      Divider().color($r('app.color.line'))
      this.summaryButton({ title: '实际学习时间', value: elapsedLabel($$.data.totalMs), group: ReviewGroup.Time })
      if (this.openGroup === ReviewGroup.Time) {
        this.segmentDetails({ items: $$.data.segments, emptyText: '该周暂无专注记录' })
      }
      Divider().color($r('app.color.line'))
      this.summaryButton({ title: '到期后完成', value: $$.data.lateCompleted.length + ' 项', group: ReviewGroup.Late })
      if (this.openGroup === ReviewGroup.Late) {
        this.taskDetails({ items: $$.data.lateCompleted })
      }
      Divider().color($r('app.color.line'))
      this.summaryButton({ title: '已到期未完成', value: $$.data.overdue.length + ' 项', group: ReviewGroup.Overdue })
      if (this.openGroup === ReviewGroup.Overdue) {
        this.taskDetails({ items: $$.data.overdue })
      }
    }.alignItems(HorizontalAlign.Start).frostedSurface()
  }

  @Builder
  private content($$: ReviewContent) {
    Column({ space: Ui.gap }) {
      WeekSwitcher({ weekStart: $$.weekStart, caption: this.weekOffset === 0 ? '本周' : '历史周',
        busy: this.busy, disableNext: this.weekOffset === 0,
        onMove: (delta: number): void => this.moveReviewWeek(delta),
        onToday: (): void => this.moveReviewWeek(-this.weekOffset) })
      this.goalAndStreakCard({ weekStart: $$.weekStart, data: $$.data, analytics: $$.analytics, streak: $$.streak })
      if (this.wide) {
        Row({ space: Ui.gap }) {
          Column({ space: Ui.gap }) {
            this.dailyChartCard({ weekStart: $$.weekStart, data: $$.data, analytics: $$.analytics, streak: $$.streak })
            this.taskAnalyticsCard({ weekStart: $$.weekStart, data: $$.data, analytics: $$.analytics, streak: $$.streak })
          }.layoutWeight(1)
          Column() {
            this.details({ weekStart: $$.weekStart, data: $$.data, analytics: $$.analytics, streak: $$.streak })
          }.layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top)
      } else {
        this.dailyChartCard({ weekStart: $$.weekStart, data: $$.data, analytics: $$.analytics, streak: $$.streak })
        this.taskAnalyticsCard({ weekStart: $$.weekStart, data: $$.data, analytics: $$.analytics, streak: $$.streak })
        this.details({ weekStart: $$.weekStart, data: $$.data, analytics: $$.analytics, streak: $$.streak })
      }
    }.width('100%')
  }

  private reviewForSelectedWeek(): WeeklyReview {
    return weeklyReviewForWeek(this.snapshot, this.selectedWeekStart(), this.nowMs);
  }

  private analyticsForSelectedWeek(): WeeklyAnalytics {
    const weekStart = this.selectedWeekStart();
    const data = weeklyReviewForWeek(this.snapshot, weekStart, this.nowMs);
    return weeklyAnalytics(this.snapshot, data, weekStart, this.nowMs);
  }

  build() {
    Column() {
      this.content({
        weekStart: this.selectedWeekStart(),
        data: this.reviewForSelectedWeek(),
        analytics: this.analyticsForSelectedWeek(),
        streak: studyStreakDays(this.snapshot.focusSegments, this.nowMs)
      })
    }.width('100%').onAreaChange((_old: Area, area: Area): void => { this.wide = Number(area.width) >= 640; })
  }
}
