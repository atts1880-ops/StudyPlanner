import type { ActiveFocus, Course, FocusSegment, PlannerSnapshot, ScheduledTask, Task } from '../model/PlannerModels';
import { DAY_MINUTES, MINUTE_MS, WEEK_MINUTES, formatDate, formatTime, startOfBeijingWeek } from '../logic/BeijingTime';
import { DEFAULT_WEEKLY_GOAL_MINUTES, POMODORO_PRESETS, WEEKLY_GOAL_PRESETS, focusElapsedMs, pomodoroProgress,
  studyStreakDays, suggestedRemaining, todaySummary, weeklyAnalytics, weeklyReview,
  weeklyReviewForWeek } from '../logic/Workbench';
import type { DailyStudyStat, PomodoroProgress, TaskStudyStat, TodaySummary, WeeklyAnalytics,
  WeeklyReview } from '../logic/Workbench';
import { parseDuration } from '../logic/Validation';
import { ChoiceButton, PlannerField } from './PlannerControls';
import { courseColor } from './CourseTimetable';

function emptySnapshot(): PlannerSnapshot {
  return { courses: [], tasks: [], archivedTasks: [], availability: [], inputRevision: 0, planRevision: -1, planGeneration: 0,
    plan: null, activeFocus: null, focusSegments: [] };
}

@Styles function frostedSurface() {
  .width('100%').padding(18).borderRadius(20).backgroundColor($r('app.color.glass_surface'))
  .backdropBlur(20)
  .border({ width: 1.2, color: $r('app.color.glass_border') })
  .shadow({ radius: 18, color: '#16103B62', offsetX: 0, offsetY: 6 })
}

function dateTime(minute: number): string {
  return formatDate(minute).substring(5) + ' ' + formatTime(minute);
}

function elapsedLabel(ms: number): string {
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
  return minutes > 0 ? minutes + 'm' : '<1m';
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

interface TodayContent { data: TodaySummary; review: WeeklyReview; streak: number; }
interface ReviewContent { weekStart: number; data: WeeklyReview; analytics: WeeklyAnalytics; streak: number; }
interface FocusContent { focus: ActiveFocus; elapsedMs: number; pomodoro: PomodoroProgress; }

@Component
export struct TodayView {
  @Prop snapshot: PlannerSnapshot = emptySnapshot();
  @Prop nowMs: number = 0;
  @Prop busy: boolean = false;
  onStart: (taskId: number) => void = (): void => {};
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
    Row({ space: 12 }) {
      Column({ space: 4 }) {
        Text(formatTime(item.start)).fontSize(17).fontWeight(FontWeight.Bold).fontColor($r('app.color.accent'))
        Text(formatTime(item.end)).fontSize(13).fontColor($r('app.color.muted'))
      }.width(54).alignItems(HorizontalAlign.Start)
      Column({ space: 4 }) {
        Text(item.name).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        Text('学习安排 · ' + (item.end - item.start) + ' 分钟' + (item.locked ? ' · 已锁定' : ''))
          .fontSize(14).fontColor($r('app.color.muted'))
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Button(this.snapshot.activeFocus?.taskId === item.taskId ? '查看专注' : '专注', { type: ButtonType.Normal })
        .fontSize(14).fontColor($r('app.color.on_accent')).backgroundColor($r('app.color.accent'))
        .borderRadius(10).constraintSize({ minHeight: 48 }).accessibilityText('专注：' + item.name)
        .enabled(!this.busy && (this.snapshot.activeFocus === null || this.snapshot.activeFocus.taskId === item.taskId))
        .onClick((): void => this.onStart(item.taskId))
    }.width('100%').padding({ top: 8, bottom: 8 })
  }

  @Builder
  private taskRow(item: Task, unscheduledMinutes: number) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 4 }) {
        Text(item.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        Text(formatDate(item.deadline) + ' 截止')
          .fontSize(14).fontColor($r('app.color.muted'))
        if (unscheduledMinutes > 0) {
          Text(unscheduledMinutes + ' 分钟未安排').fontSize(14).fontColor($r('app.color.muted'))
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
    }.width('100%').padding(10).constraintSize({ minHeight: 48 })
    .borderRadius(10).backgroundColor($r('app.color.field')).enabled(!this.busy)
    .onClick((): void => this.onTask(item.id))
  }

  private greeting(): string {
    const hour = Number(formatTime(Math.floor(this.nowMs / MINUTE_MS)).substring(0, 2));
    if (hour < 12) {
      return '早上好，开始今天的学习';
    }
    return hour < 18 ? '下午好，按自己的节奏学习' : '晚上好，留一点时间给进步';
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
      Row({ space: 12 }) {
        Row().width(4).height(56).borderRadius(2).backgroundColor(courseColor(course.colorIndex))
        Column({ space: 5 }) {
          Text(formatTime(course.start) + '—' + formatTime(course.end))
            .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
          Text(course.name).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          if ((course.teacher ?? '') !== '' || course.location !== '') {
            Text([course.teacher ?? '', course.location].filter((s: string): boolean => s !== '').join(' · '))
              .fontSize(13).fontColor($r('app.color.muted'))
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Text(this.courseStatus(course)).fontSize(12)
          .fontColor(this.courseStatus(course) === '进行中' ? $r('app.color.accent') : $r('app.color.muted'))
          .padding({ left: 8, right: 8, top: 5, bottom: 5 }).borderRadius(8)
          .backgroundColor($r('app.color.surface'))
      }.width('100%').padding(12).alignItems(VerticalAlign.Top)
    }.width('100%').padding(0).borderRadius(12).backgroundColor($r('app.color.field'))
      .accessibilityText(course.name + '，' + formatTime(course.start) + '至' + formatTime(course.end) +
        '，' + this.courseStatus(course) + '，点击查看课程')
      .enabled(!this.busy).onClick((): void => this.onCourse(course))
  }

  @Builder
  private todayCourses($$: TodayContent) {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text('今日课程').fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Blank()
        Text(this.weekday()).fontSize(12).fontColor($r('app.color.accent'))
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .backgroundColor($r('app.color.field')).borderRadius(12)
      }.width('100%')
      if ($$.data.courses.length === 0) {
        Column({ space: 10 }) {
          Text('今日无课，好好休息').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text('留一点时间复习，也留一点时间给自己。').fontSize(13).fontColor($r('app.color.muted'))
            .textAlign(TextAlign.Center)
        }.width('100%').constraintSize({ minHeight: this.wide ? 240 : 150 }).justifyContent(FlexAlign.Center)
      } else {
        Text('共 ' + $$.data.courses.length + ' 次课程 · 按上课时间排列')
          .fontSize(13).fontColor($r('app.color.muted'))
        ForEach($$.data.courses, (course: Course) => { this.courseRow(course) },
          (course: Course): string => course.id + '/' + course.name + '/' + course.start + '/' + course.end +
            '/' + course.teacher + '/' + course.location + '/' + course.colorIndex)
      }
      Button('查看周课表  ›', { type: ButtonType.Normal }).fontSize(14)
        .fontColor($r('app.color.accent')).backgroundColor(Color.Transparent).padding(0)
        .constraintSize({ minHeight: 44 }).width('100%').borderRadius(10)
        .enabled(!this.busy).onClick(this.onCourses)
    }.alignItems(HorizontalAlign.Start).frostedSurface()
  }

  @Builder
  private overview($$: TodayContent) {
    Column({ space: 10 }) {
      Text(this.greeting()).fontSize(15).fontColor($r('app.color.header_ink'))
      Row({ space: 10 }) {
        Text(formatTime(Math.floor(this.nowMs / MINUTE_MS))).fontSize(52).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.header_ink')).maxLines(1)
        Text(this.seconds()).fontSize(22).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.header_hint')).margin({ bottom: 7 })
      }.width('100%').alignItems(VerticalAlign.Bottom).accessibilityGroup(true)
        .accessibilityText('当前时间 ' + formatTime(Math.floor(this.nowMs / MINUTE_MS)))
      Text(formatDate(Math.floor(this.nowMs / MINUTE_MS)) + '  ' + this.weekday())
        .fontSize(13).fontColor($r('app.color.header_hint'))
      Row({ space: 12 }) {
        Column({ space: 4 }) {
          Text(String($$.data.courses.length + $$.data.scheduled.length)).fontSize(23).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.header_ink'))
          Text('今日安排').fontSize(12).fontColor($r('app.color.header_hint'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Column({ space: 4 }) {
          Text(String($$.review.completed.length)).fontSize(23).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.header_ink'))
          Text('本周完成').fontSize(12).fontColor($r('app.color.header_hint'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Column({ space: 4 }) {
          Text(String(Math.floor($$.review.totalMs / MINUTE_MS))).fontSize(23).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.header_ink'))
          Text('学习分钟').fontSize(12).fontColor($r('app.color.header_hint'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
    }.width('100%').padding(20).alignItems(HorizontalAlign.Start).borderRadius(22)
      .linearGradient({ angle: 100, colors: [[$r('app.color.header'), 0], [$r('app.color.hero_end'), 1]] })
      .border({ width: 1, color: $r('app.color.sidebar_line') })
      .shadow({ radius: 20, color: '#1F103B62', offsetX: 0, offsetY: 8 })
  }

  @Builder
  private quickAction(title: string, hint: string, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Column({ space: 5 }) {
          Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text(hint).fontSize(12).fontColor($r('app.color.muted'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Text('›').fontSize(22).fontColor($r('app.color.accent'))
      }.width('100%').padding(14)
    }.width('100%').constraintSize({ minHeight: 78 }).borderRadius(18)
      .backgroundColor($r('app.color.glass_surface')).backdropBlur(18)
      .border({ width: 1.2, color: $r('app.color.glass_border') })
      .shadow({ radius: 14, color: '#12103B62', offsetX: 0, offsetY: 4 })
      .accessibilityText(title + '，' + hint).enabled(!this.busy).onClick(action)
  }

  @Builder
  private quickActions() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Column() { this.quickAction('新增任务', '记录作业与复习', this.onNewTask) }.layoutWeight(1)
        Column() { this.quickAction('安排本周', '课程与学习时间', this.onPlan) }.layoutWeight(1)
      }.width('100%')
      Row({ space: 10 }) {
        Column() { this.quickAction('开始专注', '记录实际学习时长', this.onOpenFocus) }.layoutWeight(1)
        Column() { this.quickAction('查看复盘', '完成与延期情况', this.onReview) }.layoutWeight(1)
      }.width('100%')
    }.width('100%')
  }

  @Builder
  private agenda($$: TodayContent) {
    Column({ space: 12 }) {
      Row() {
        Text('今日学习安排').fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Blank()
        Text($$.data.scheduled.length + ' 项安排').fontSize(13).fontColor($r('app.color.muted'))
      }.width('100%')
      if ($$.data.stale) {
        Text('计划待更新，请根据最新进度重新生成。').fontSize(14).fontColor($r('app.color.danger'))
      }
      if ($$.data.scheduled.length === 0) {
        Text('今天还没有已确认的学习安排。').fontSize(14).fontColor($r('app.color.muted')).padding({ top: 8, bottom: 8 })
      }
      ForEach($$.data.scheduled, (item: ScheduledTask) => { this.agendaRow(item) },
        (item: ScheduledTask): string => item.taskId + '/' + item.name + '/' + item.start + '/' + item.end +
          '/' + item.locked)
      if (!$$.data.hasWeekPlan || $$.data.stale) {
        ChoiceButton({ label: $$.data.stale ? '更新周计划' : '生成本周计划', locked: this.busy,
          selected: true, onTap: this.onPlan })
      }
    }.alignItems(HorizontalAlign.Start).frostedSurface()
  }

  @Builder
  private deadlineCards($$: TodayContent) {
    Column({ space: 14 }) {
      Column({ space: 12 }) {
        Row() {
          Text('即将截止').fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          Blank()
          Text('48 小时内').fontSize(12).fontColor($r('app.color.muted'))
        }.width('100%')
        if ($$.data.upcoming.length === 0) {
          Text('未来 48 小时没有到期任务。').fontSize(14).fontColor($r('app.color.muted'))
        }
        ForEach($$.data.upcoming, (item: Task) => { this.taskRow(item, 0) }, taskKey)
      }.alignItems(HorizontalAlign.Start).frostedSurface()
      Column({ space: 12 }) {
        Text('本周未安排').fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        if ($$.data.unscheduled.length === 0) {
          Text($$.data.hasWeekPlan ? '当前没有未安排的任务。' : '确认周计划后，在这里查看未安排的任务。')
            .fontSize(14).fontColor($r('app.color.muted'))
        }
        ForEach($$.data.unscheduled, (item: Task) => {
          this.taskRow(item, $$.data.unscheduledMinutes.get(item.id) ?? 0)
        }, (item: Task): string => taskKey(item) + '/' + $$.data.unscheduledMinutes.get(item.id))
      }.alignItems(HorizontalAlign.Start).frostedSurface()
    }.width('100%')
  }

  private goalMinutes(): number {
    return this.snapshot.weeklyGoalMinutes ?? DEFAULT_WEEKLY_GOAL_MINUTES;
  }

  private goalPercent(totalMs: number): number {
    return Math.min(100, Math.round((totalMs / (this.goalMinutes() * MINUTE_MS)) * 100));
  }

  @Builder
  private progressCard($$: TodayContent) {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text('本周学习进展').fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Blank()
        Text('连续 ' + $$.streak + ' 天').fontSize(12).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.accent')).padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .borderRadius(12).backgroundColor($r('app.color.scheduled_surface'))
      }.width('100%')
      Row({ space: 8 }) {
        Text('周目标 ' + Math.floor($$.review.totalMs / MINUTE_MS) + ' / ' + this.goalMinutes() + ' 分钟')
          .fontSize(13).fontColor($r('app.color.muted')).layoutWeight(1)
        Text(this.goalPercent($$.review.totalMs) + '%').fontSize(13).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.accent'))
      }.width('100%')
      Stack({ alignContent: Alignment.Start }) {
        Row().width('100%').height(8).borderRadius(4).backgroundColor($r('app.color.field'))
        Row().width(this.goalPercent($$.review.totalMs) + '%').height(8).borderRadius(4)
          .backgroundColor($r('app.color.accent'))
      }.width('100%')
      Text('已完成 ' + $$.review.completed.length + ' 项 · 超期完成 ' + $$.review.lateCompleted.length +
        ' 项 · 到期未完成 ' + $$.review.overdue.length + ' 项').fontSize(14).fontColor($r('app.color.muted'))
      if (this.snapshot.activeFocus !== null) {
        ChoiceButton({ label: this.snapshot.activeFocus.paused ? '继续当前专注' : '查看正在进行的专注',
          selected: true, locked: this.busy, onTap: this.onOpenFocus })
      }
      Button('查看本周复盘', { type: ButtonType.Normal }).width('100%').height(44).borderRadius(22)
        .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        .backgroundColor($r('app.color.field')).border({ width: 1, color: $r('app.color.glass_border') })
        .enabled(!this.busy).onClick(this.onReview)
    }.alignItems(HorizontalAlign.Start).frostedSurface()
  }

  @Builder
  private content($$: TodayContent) {
    Column({ space: 16 }) {
      this.overview({ data: $$.data, review: $$.review, streak: $$.streak })
      if (this.wide) {
        Row({ space: 16 }) {
          Column({ space: 16 }) {
            this.todayCourses({ data: $$.data, review: $$.review, streak: $$.streak })
            this.agenda({ data: $$.data, review: $$.review, streak: $$.streak })
          }.layoutWeight(1.2)
          Column({ space: 16 }) {
            this.quickActions()
            this.deadlineCards({ data: $$.data, review: $$.review, streak: $$.streak })
            this.progressCard({ data: $$.data, review: $$.review, streak: $$.streak })
          }.layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top)
      } else {
        this.todayCourses({ data: $$.data, review: $$.review, streak: $$.streak })
        this.quickActions()
        this.agenda({ data: $$.data, review: $$.review, streak: $$.streak })
        this.deadlineCards({ data: $$.data, review: $$.review, streak: $$.streak })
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
  onStart: (taskId: number) => void = (): void => {};
  onPause: (sessionId: number) => void = (): void => {};
  onResume: (sessionId: number) => void = (): void => {};
  onFinish: (sessionId: number, remaining: number) => void = (): void => {};
  @State private feedbackSessionId: number = -1;
  @State private remainingInput: string = '';
  @State private editedEstimate: boolean = false;
  @State private feedbackError: string = '';
  @State private pomodoroMode: boolean = true;
  @State private pomodoroMinutes: number = 25;
  @State private roundSessionId: number = -1;
  @State private roundBaseMs: number = 0;
  @State private roundIndex: number = 1;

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

  private currentRoundBase(focus: ActiveFocus): number {
    return this.roundSessionId === focus.id ? this.roundBaseMs : 0;
  }

  private currentRound(focus: ActiveFocus): number {
    return this.roundSessionId === focus.id ? this.roundIndex : 1;
  }

  private pomodoroState(focus: ActiveFocus): PomodoroProgress {
    return pomodoroProgress(this.elapsed(focus), this.pomodoroMinutes, this.currentRoundBase(focus));
  }

  private startNextPomodoro(focus: ActiveFocus): void {
    this.roundBaseMs = this.elapsed(focus);
    this.roundIndex = this.currentRound(focus) + 1;
    this.roundSessionId = focus.id;
    if (focus.paused) {
      this.onResume(focus.id);
    }
  }

  private estimateText(focus: ActiveFocus): string {
    return this.editedEstimate ? this.remainingInput : String(suggestedRemaining(focus.initialRemaining, this.elapsed(focus)));
  }

  private suggestsDone(focus: ActiveFocus): boolean {
    return !this.editedEstimate && suggestedRemaining(focus.initialRemaining, this.elapsed(focus)) === 0;
  }

  private beginFeedback(focus: ActiveFocus): void {
    this.feedbackSessionId = focus.id;
    this.remainingInput = '';
    this.editedEstimate = false;
    this.feedbackError = '';
    if (!focus.paused) {
      this.onPause(focus.id);
    }
  }

  private saveRemainder(focus: ActiveFocus): void {
    const remaining = parseDuration(this.estimateText(focus));
    if (!Number.isFinite(remaining)) {
      this.feedbackError = '请填写 1～1440 的整数分钟，或选择「标记已完成」。';
      return;
    }
    this.onFinish(focus.id, remaining);
  }

  @Builder
  private modeSelector() {
    Column({ space: 12 }) {
      Row({ space: 4 }) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 6 }) {
            Image($r('app.media.tomato')).width(16).height(16).opacity(this.pomodoroMode ? 1 : 0.45)
              .accessibilityLevel('no')
            Text('番茄钟').fontSize(14)
              .fontWeight(this.pomodoroMode ? FontWeight.Bold : FontWeight.Medium)
              .fontColor(this.pomodoroMode ? $r('app.color.ink') : $r('app.color.muted'))
          }.padding({ left: 18, right: 18, top: 9, bottom: 9 })
        }.borderRadius(20).padding(0)
          .backgroundColor(this.pomodoroMode ? $r('app.color.surface') : Color.Transparent)
          .shadow(this.pomodoroMode ? { radius: 8, color: '#14103B62', offsetX: 0, offsetY: 2 } :
            { radius: 0, color: Color.Transparent })
          .enabled(!this.busy).onClick((): void => { this.pomodoroMode = true; })
        Button({ type: ButtonType.Normal }) {
          Text('自由计时').fontSize(14)
            .fontWeight(!this.pomodoroMode ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(!this.pomodoroMode ? $r('app.color.ink') : $r('app.color.muted'))
            .padding({ left: 18, right: 18, top: 9, bottom: 9 })
        }.borderRadius(20).padding(0)
          .backgroundColor(!this.pomodoroMode ? $r('app.color.surface') : Color.Transparent)
          .shadow(!this.pomodoroMode ? { radius: 8, color: '#14103B62', offsetX: 0, offsetY: 2 } :
            { radius: 0, color: Color.Transparent })
          .enabled(!this.busy).onClick((): void => { this.pomodoroMode = false; })
      }.padding(4).borderRadius(24).backgroundColor($r('app.color.field'))
      if (this.pomodoroMode) {
        Row({ space: 10 }) {
          ForEach(POMODORO_PRESETS, (minutes: number) => {
            Button(minutes + ' 分钟', { type: ButtonType.Normal })
              .fontSize(13).fontWeight(this.pomodoroMinutes === minutes ? FontWeight.Bold : FontWeight.Medium)
              .fontColor(this.pomodoroMinutes === minutes ? $r('app.color.tomato') : $r('app.color.muted'))
              .backgroundColor(this.pomodoroMinutes === minutes ? $r('app.color.tomato_soft') : Color.Transparent)
              .border({ width: 1, color: this.pomodoroMinutes === minutes ? $r('app.color.tomato') : $r('app.color.line') })
              .borderRadius(18).padding({ left: 16, right: 16 }).constraintSize({ minHeight: 34 })
              .enabled(!this.busy).onClick((): void => { this.pomodoroMinutes = minutes; })
          }, (minutes: number): string => String(minutes))
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Center)
  }

  @Builder
  private progressFeedback($$: FocusContent) {
    Column({ space: 12 }) {
      Text('这项任务还需要多久？').fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      PlannerField({ label: '预计剩余（分钟）', hint: '1～1440', value: this.estimateText($$.focus),
        error: this.feedbackError, numeric: true, locked: this.busy, onValueChange: (value: string): void => {
          this.remainingInput = value; this.editedEstimate = true; this.feedbackError = '';
        } })
      ChoiceButton({ label: '保存剩余耗时并结束', selected: !this.suggestsDone($$.focus), locked: this.busy,
        onTap: (): void => this.saveRemainder($$.focus) })
      ChoiceButton({ label: '标记已完成并结束', selected: this.suggestsDone($$.focus), locked: this.busy,
        onTap: (): void => this.onFinish($$.focus.id, 0) })
      Button('返回暂停状态', { type: ButtonType.Normal }).fontSize(14).fontColor($r('app.color.muted'))
        .backgroundColor(Color.Transparent).constraintSize({ minHeight: 40 }).width('100%')
        .enabled(!this.busy).onClick((): void => { this.feedbackSessionId = -1; })
    }.alignItems(HorizontalAlign.Start).frostedSurface()
  }

  private activeStatusText(focus: ActiveFocus, pomodoro: PomodoroProgress): string {
    if (!this.pomodoroMode) {
      return focus.paused ? '已暂停' : '自由专注中';
    }
    if (pomodoro.completed) {
      return '本轮番茄已完成';
    }
    return (focus.paused ? '已暂停 · ' : '') + '第 ' + this.currentRound(focus) + ' 轮';
  }

  private ringProgress(pomodoro: PomodoroProgress, elapsedMs: number): number {
    if (this.pomodoroMode) {
      return Math.round(pomodoro.ratio * 100);
    }
    const cycleMs = 60 * MINUTE_MS;
    return Math.round(((elapsedMs % cycleMs) / cycleMs) * 100);
  }

  private ringColor(pomodoro: PomodoroProgress): Resource {
    if (!this.pomodoroMode) {
      return $r('app.color.accent');
    }
    return pomodoro.completed ? $r('app.color.tomato_leaf') : $r('app.color.tomato');
  }

  @Builder
  private active($$: FocusContent) {
    Column({ space: 16 }) {
      if (!(this.feedbackSessionId === $$.focus.id && $$.focus.paused)) {
        this.modeSelector()
      }
      Column({ space: 18 }) {
        Row({ space: 6 }) {
          Row().width(7).height(7).borderRadius(4)
            .backgroundColor(this.pomodoroMode ? $r('app.color.tomato') : $r('app.color.accent'))
          Text(this.taskName($$.focus.taskId) + ' · 预计 ' + $$.focus.initialRemaining + ' 分钟')
            .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.padding({ left: 12, right: 12, top: 6, bottom: 6 }).borderRadius(16)
          .backgroundColor($r('app.color.field'))

        Stack({ alignContent: Alignment.Center }) {
          Progress({ value: this.ringProgress($$.pomodoro, $$.elapsedMs), total: 100, type: ProgressType.Ring })
            .width(208).height(208)
            .color(this.ringColor($$.pomodoro))
            .backgroundColor($r('app.color.field'))
            .style({ strokeWidth: 9 })
          Column({ space: 6 }) {
            if (this.pomodoroMode) {
              Image($r('app.media.tomato')).width(24).height(24).accessibilityLevel('no')
            }
            Text(this.pomodoroMode ? countdownLabel($$.pomodoro.remainingMs) : timerLabel($$.elapsedMs))
              .fontSize(40).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
              .accessibilityText(this.pomodoroMode ?
                '番茄钟剩余 ' + countdownLabel($$.pomodoro.remainingMs) + '，本次实际学习 ' + elapsedLabel($$.elapsedMs) :
                '本次实际学习 ' + elapsedLabel($$.elapsedMs))
            Text(this.activeStatusText($$.focus, $$.pomodoro)).fontSize(13).fontWeight(FontWeight.Medium)
              .fontColor(this.pomodoroMode && $$.pomodoro.completed ? $r('app.color.tomato_leaf') : $r('app.color.muted'))
          }.alignItems(HorizontalAlign.Center)
        }.width(208).height(208)

        Text('累计实学 ' + elapsedLabel($$.elapsedMs)).fontSize(13).fontColor($r('app.color.muted'))

        if (!(this.feedbackSessionId === $$.focus.id && $$.focus.paused)) {
          if (this.pomodoroMode && $$.pomodoro.completed) {
            Text('已完成 ' + this.pomodoroMinutes + ' 分钟番茄目标，可以稍作休息或开启下一轮。')
              .fontSize(13).fontColor($r('app.color.accent')).textAlign(TextAlign.Center)
              .width('100%').padding({ left: 14, right: 14, top: 10, bottom: 10 }).borderRadius(14)
              .backgroundColor($r('app.color.scheduled_surface'))
            Button('再来一轮番茄（' + this.pomodoroMinutes + ' 分钟）', { type: ButtonType.Normal })
              .width('100%').height(48).borderRadius(24).fontSize(15).fontWeight(FontWeight.Bold)
              .fontColor(Color.White).backgroundColor($r('app.color.tomato'))
              .enabled(!this.busy).onClick((): void => this.startNextPomodoro($$.focus))
          } else {
            Button($$.focus.paused ? '继续专注' : '暂停专注', { type: ButtonType.Normal })
              .width('100%').height(48).borderRadius(24).fontSize(15).fontWeight(FontWeight.Bold)
              .fontColor(this.pomodoroMode ? Color.White : $r('app.color.on_accent'))
              .backgroundColor(this.pomodoroMode ? $r('app.color.tomato') : $r('app.color.accent'))
              .enabled(!this.busy).onClick((): void => {
                if ($$.focus.paused) { this.onResume($$.focus.id); } else { this.onPause($$.focus.id); }
              })
          }
          Row({ space: 18 }) {
            if (this.pomodoroMode && $$.pomodoro.completed) {
              Button($$.focus.paused ? '继续计时' : '暂停休息', { type: ButtonType.Normal })
                .fontSize(14).fontColor($r('app.color.muted')).backgroundColor(Color.Transparent)
                .constraintSize({ minHeight: 40 }).enabled(!this.busy).onClick((): void => {
                  if ($$.focus.paused) { this.onResume($$.focus.id); } else { this.onPause($$.focus.id); }
                })
            }
            Button('结束并记录进度', { type: ButtonType.Normal })
              .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
              .backgroundColor(Color.Transparent).constraintSize({ minHeight: 40 })
              .enabled(!this.busy).onClick((): void => this.beginFeedback($$.focus))
          }.justifyContent(FlexAlign.Center)
        }
      }.width('100%').padding({ left: 20, right: 20, top: 24, bottom: 20 }).alignItems(HorizontalAlign.Center)
        .borderRadius(24).backgroundColor($r('app.color.glass_surface')).backdropBlur(20)
        .border({ width: 1.2, color: $r('app.color.glass_border') })
        .shadow({ radius: 22, color: '#16103B62', offsetX: 0, offsetY: 8 })
      if (this.feedbackSessionId === $$.focus.id && $$.focus.paused) {
        this.progressFeedback({ focus: $$.focus, elapsedMs: $$.elapsedMs, pomodoro: $$.pomodoro })
      }
    }.width('100%')
  }

  build() {
    Column({ space: 16 }) {
      if (this.snapshot.activeFocus !== null) {
        this.active({
          focus: this.snapshot.activeFocus,
          elapsedMs: this.elapsed(this.snapshot.activeFocus),
          pomodoro: this.pomodoroState(this.snapshot.activeFocus)
        })
      } else {
        this.modeSelector()
        Column({ space: 12 }) {
          Text('选择任务开始学习').fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          if (this.pending().length === 0) {
            Text('暂无待完成任务。请先在「任务」中添加作业或复习任务。').fontSize(14).fontColor($r('app.color.muted'))
          }
          ForEach(this.pending(), (task: Task) => {
            Row({ space: 10 }) {
              Column({ space: 5 }) {
                Text(task.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
                Text(formatDate(task.deadline) + ' 截止')
                  .fontSize(13).fontColor($r('app.color.muted'))
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              Button('开始', { type: ButtonType.Normal }).fontSize(14).fontWeight(FontWeight.Medium).borderRadius(20)
                .padding({ left: 18, right: 18 }).constraintSize({ minHeight: 40 })
                .backgroundColor(this.pomodoroMode ? $r('app.color.tomato') : $r('app.color.accent'))
                .fontColor(this.pomodoroMode ? Color.White : $r('app.color.on_accent'))
                .accessibilityText('开始专注：' + task.name).enabled(!this.busy).onClick((): void => this.onStart(task.id))
            }.width('100%').padding({ top: 6, bottom: 6 })
          }, taskKey)
        }.alignItems(HorizontalAlign.Start).frostedSurface()
      }
    }.width('100%')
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
  @State private openGroup: ReviewGroup = ReviewGroup.None;
  @State private weekOffset: number = 0;
  @State private editingGoal: boolean = false;
  @State private goalInput: string = '';
  @State private goalError: string = '';
  @State private openDay: number = -1;

  private selectedWeekStart(): number {
    return startOfBeijingWeek(Math.floor(this.nowMs / MINUTE_MS)) + this.weekOffset * WEEK_MINUTES;
  }

  private weekRangeLabel(monday: number): string {
    return formatDate(monday) + ' 至 ' + formatDate(monday + 6 * DAY_MINUTES);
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
    return Math.min(100, Math.round((totalMs / (this.goalMinutes() * MINUTE_MS)) * 100));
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
        Text($$.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          .layoutWeight(1).textAlign(TextAlign.Start)
        Text($$.value).fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.accent'))
        Text(this.openGroup === $$.group ? '收起' : '展开').fontSize(13).fontColor($r('app.color.muted'))
      }.width('100%').padding({ top: 10, bottom: 10, left: 12, right: 12 })
    }.constraintSize({ minHeight: 48 }).width('100%').backgroundColor($r('app.color.field'))
    .border({ width: 1, color: $r('app.color.glass_border') }).borderRadius(14).enabled(!this.busy).onClick((): void => {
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
          Button('查看', { type: ButtonType.Normal }).constraintSize({ minHeight: 48 }).fontSize(14)
            .backgroundColor($r('app.color.field')).fontColor($r('app.color.accent')).borderRadius(10)
            .accessibilityText('查看任务：' + task.name).enabled(!this.busy).onClick((): void => this.onTask(task.id))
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
  private weekSwitcher($$: ReviewContent) {
    Row({ space: 8 }) {
      Button('‹', { type: ButtonType.Normal }).width(36).height(36).padding(0).borderRadius(18)
        .fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
        .backgroundColor($r('app.color.field'))
        .border({ width: 1, color: $r('app.color.glass_border') })
        .accessibilityText('上一周复盘').enabled(!this.busy).onClick((): void => this.moveReviewWeek(-1))
      Column({ space: 2 }) {
        Text(this.weekRangeLabel($$.weekStart)).fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Row({ space: 6 }) {
          Text(this.weekOffset === 0 ? '本周 · 北京时间' : '历史周 · 北京时间')
            .fontSize(12).fontColor($r('app.color.muted'))
          if (this.weekOffset < 0) {
            Text('回到本周').fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
              .onClick((): void => { this.moveReviewWeek(-this.weekOffset); })
          }
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Center)
      Button('›', { type: ButtonType.Normal }).width(36).height(36).padding(0).borderRadius(18)
        .fontSize(20).fontWeight(FontWeight.Medium)
        .fontColor(this.weekOffset < 0 ? $r('app.color.accent') : $r('app.color.muted'))
        .backgroundColor($r('app.color.field'))
        .border({ width: 1, color: $r('app.color.glass_border') })
        .accessibilityText('下一周复盘').enabled(!this.busy && this.weekOffset < 0)
        .onClick((): void => this.moveReviewWeek(1))
    }.width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 }).borderRadius(20)
      .backgroundColor($r('app.color.glass_surface')).backdropBlur(20)
      .border({ width: 1.2, color: $r('app.color.glass_border') })
      .shadow({ radius: 14, color: '#12103B62', offsetX: 0, offsetY: 4 })
  }

  @Builder
  private goalAndStreakCard($$: ReviewContent) {
    Column({ space: 14 }) {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          Column({ space: 4 }) {
            Text(this.weekOffset === 0 ? '本周实学' : '该周实学').fontSize(12).fontColor($r('app.color.header_hint'))
            Text(elapsedLabel($$.data.totalMs)).fontSize(24).fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.header_ink'))
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Column({ space: 4 }) {
            Text('连续打卡').fontSize(12).fontColor($r('app.color.header_hint'))
            Text($$.streak + ' 天').fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.sidebar_accent'))
          }.alignItems(HorizontalAlign.End)
        }.width('100%')
        Stack({ alignContent: Alignment.Start }) {
          Row().width('100%').height(6).borderRadius(3).backgroundColor($r('app.color.sidebar_line'))
          Row().width(this.goalPercent($$.data.totalMs) + '%').height(6).borderRadius(3)
            .backgroundColor($r('app.color.sidebar_accent'))
        }.width('100%')
        Row({ space: 8 }) {
          Text('周目标 ' + Math.floor($$.data.totalMs / MINUTE_MS) + ' / ' + this.goalMinutes() + ' 分钟 · ' +
            (this.goalPercent($$.data.totalMs) >= 100 ? '已达成' : this.goalPercent($$.data.totalMs) + '%'))
            .fontSize(12).fontColor($r('app.color.header_hint')).layoutWeight(1)
          Text(this.editingGoal ? '收起' : '调整目标 ›').fontSize(12).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.sidebar_accent'))
            .onClick((): void => {
              if (this.editingGoal) { this.editingGoal = false; } else { this.openGoalEditor(); }
            })
        }.width('100%')
      }.width('100%').padding(20).borderRadius(22)
        .linearGradient({ angle: 110, colors: [[$r('app.color.header'), 0], [$r('app.color.hero_end'), 1]] })
        .border({ width: 1, color: $r('app.color.sidebar_line') })
        .shadow({ radius: 20, color: '#1F103B62', offsetX: 0, offsetY: 8 })

      if (this.editingGoal) {
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            ForEach(WEEKLY_GOAL_PRESETS, (minutes: number) => {
              Button(goalPresetLabel(minutes), { type: ButtonType.Normal })
                .layoutWeight(1).constraintSize({ minHeight: 36 }).borderRadius(18).fontSize(13)
                .fontWeight(this.goalInput === String(minutes) ? FontWeight.Bold : FontWeight.Medium)
                .fontColor(this.goalInput === String(minutes) ? $r('app.color.on_accent') : $r('app.color.muted'))
                .backgroundColor(this.goalInput === String(minutes) ? $r('app.color.accent') : $r('app.color.field'))
                .enabled(!this.busy).onClick((): void => { this.goalInput = String(minutes); this.goalError = ''; })
            }, (minutes: number): string => String(minutes))
          }.width('100%')
          PlannerField({ label: '自定义每周目标（分钟）', value: this.goalInput, hint: '30～10080，默认 300',
            error: this.goalError, numeric: true, locked: this.busy,
            onValueChange: (value: string): void => { this.goalInput = value; this.goalError = ''; } })
          Row({ space: 10 }) {
            Button('取消', { type: ButtonType.Normal }).layoutWeight(1).height(42).borderRadius(21).fontSize(14)
              .fontColor($r('app.color.muted')).backgroundColor($r('app.color.field'))
              .enabled(!this.busy).onClick((): void => { this.editingGoal = false; })
            Button('保存目标', { type: ButtonType.Normal }).layoutWeight(2).height(42).borderRadius(21).fontSize(14)
              .fontWeight(FontWeight.Bold).fontColor($r('app.color.on_accent'))
              .backgroundColor($r('app.color.accent')).enabled(!this.busy).onClick((): void => this.submitGoal())
          }.width('100%')
        }.alignItems(HorizontalAlign.Start).frostedSurface()
      }
    }.width('100%')
  }

  @Builder
  private dailyChartCard($$: ReviewContent) {
    Column({ space: 14 }) {
      Row({ space: 8 }) {
        Text('每日学习趋势').fontSize(17).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Blank()
        Text('点击日期查看明细').fontSize(12).fontColor($r('app.color.muted'))
      }.width('100%')
      Row({ space: 8 }) {
        ForEach($$.analytics.days, (day: DailyStudyStat, index: number) => {
          Column({ space: 6 }) {
            Text(dayMinutesLabel(day.totalMs)).fontSize(11)
              .fontColor(day.isToday ? $r('app.color.accent') : $r('app.color.muted'))
              .maxLines(1).height(16)
            Row().width('64%').height(barHeight(day.totalMs, $$.analytics.maxDayMs))
              .borderRadius(99)
              .backgroundColor(day.totalMs <= 0 ? $r('app.color.field') :
                (day.isToday ? $r('app.color.accent') : $r('app.color.task_accent_0')))
            Text(day.label).fontSize(12)
              .fontWeight(day.isToday ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(day.isToday ? $r('app.color.accent') : $r('app.color.muted'))
          }.layoutWeight(1).height(152).justifyContent(FlexAlign.End).alignItems(HorizontalAlign.Center)
            .borderRadius(10)
            .backgroundColor(this.openDay === index ? $r('app.color.scheduled_surface') : Color.Transparent)
            .accessibilityText('周' + day.label + '学习 ' + elapsedLabel(day.totalMs) +
              (this.openDay === index ? '，收起明细' : '，展开明细'))
            .onClick((): void => { this.openDay = this.openDay === index ? -1 : index; })
        }, (day: DailyStudyStat): string => day.date + '/' + day.totalMs + '/' + day.isToday + '/' + $$.analytics.maxDayMs)
      }.width('100%').alignItems(VerticalAlign.Bottom).padding({ top: 4, bottom: 2 })
      if (this.openDay >= 0 && this.openDay < $$.analytics.days.length) {
        Text(formatDate($$.analytics.days[this.openDay].date) + ' · 专注明细')
          .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        this.segmentDetails({ items: $$.analytics.days[this.openDay].segments, emptyText: '当天没有专注记录。' })
      } else if ($$.data.totalMs === 0) {
        Text('该周暂无专注记录，完成一次专注后这里会自动生成趋势图。')
          .fontSize(13).fontColor($r('app.color.muted'))
      }
    }.alignItems(HorizontalAlign.Start).frostedSurface()
  }

  @Builder
  private taskAnalyticsCard($$: ReviewContent) {
    Column({ space: 12 }) {
      Text('任务按时率与耗时分布').fontSize(17).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      if ($$.analytics.dueTotal === 0) {
        Text('该周没有到期的学习任务。').fontSize(14).fontColor($r('app.color.muted'))
      } else {
        Row({ space: 8 }) {
          Text('按时完成 ' + $$.analytics.onTimeCompleted + ' / ' + $$.analytics.dueTotal + ' 项')
            .fontSize(13).fontColor($r('app.color.muted')).layoutWeight(1)
          Text(Math.round($$.analytics.onTimeRate * 100) + '%').fontSize(15).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.task_accent_1'))
        }.width('100%')
        Stack({ alignContent: Alignment.Start }) {
          Row().width('100%').height(7).borderRadius(4).backgroundColor($r('app.color.field'))
          Row().width(Math.round($$.analytics.onTimeRate * 100) + '%').height(7).borderRadius(4)
            .backgroundColor($r('app.color.task_accent_1'))
        }.width('100%')
      }
      if ($$.analytics.taskStats.length > 0) {
        Divider().color($r('app.color.line'))
        Text('各任务实学时长占比').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.muted'))
        ForEach($$.analytics.taskStats, (stat: TaskStudyStat) => {
          Column({ space: 5 }) {
            Row({ space: 8 }) {
              Text(stat.name).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
                .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(elapsedLabel(stat.totalMs) + ' · ' + Math.round(stat.ratio * 100) + '%')
                .fontSize(12).fontColor($r('app.color.muted'))
            }.width('100%')
            Stack({ alignContent: Alignment.Start }) {
              Row().width('100%').height(6).borderRadius(3).backgroundColor($r('app.color.field'))
              Row().width(Math.max(4, Math.round(stat.ratio * 100)) + '%').height(6).borderRadius(3)
                .backgroundColor($r('app.color.task_accent_0'))
            }.width('100%')
          }.width('100%')
        }, (stat: TaskStudyStat): string => stat.taskId + '/' + stat.name + '/' + stat.totalMs + '/' + stat.ratio)
      }
    }.alignItems(HorizontalAlign.Start).frostedSurface()
  }

  @Builder
  private content($$: ReviewContent) {
    Column({ space: 14 }) {
      this.weekSwitcher({ weekStart: $$.weekStart, data: $$.data, analytics: $$.analytics, streak: $$.streak })
      this.goalAndStreakCard({ weekStart: $$.weekStart, data: $$.data, analytics: $$.analytics, streak: $$.streak })
      this.dailyChartCard({ weekStart: $$.weekStart, data: $$.data, analytics: $$.analytics, streak: $$.streak })
      this.taskAnalyticsCard({ weekStart: $$.weekStart, data: $$.data, analytics: $$.analytics, streak: $$.streak })
      Column({ space: 12 }) {
        Text('复盘明细').fontSize(17).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        this.summaryButton({
          title: this.weekOffset === 0 ? '本周完成的任务' : '该周完成的任务',
          value: $$.data.completed.length + ' 项',
          group: ReviewGroup.Completed
        })
        if (this.openGroup === ReviewGroup.Completed) {
          this.taskDetails({ items: $$.data.completed })
        }
        this.summaryButton({ title: '实际学习时间', value: elapsedLabel($$.data.totalMs), group: ReviewGroup.Time })
        if (this.openGroup === ReviewGroup.Time) {
          this.segmentDetails({ items: $$.data.segments, emptyText: '该周还没有专注记录。' })
        }
        Text(this.weekOffset === 0 ? '本周到期的任务' : '该周到期的任务')
          .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        this.summaryButton({ title: '超期完成', value: $$.data.lateCompleted.length + ' 项', group: ReviewGroup.Late })
        if (this.openGroup === ReviewGroup.Late) {
          this.taskDetails({ items: $$.data.lateCompleted })
        }
        this.summaryButton({ title: '已到期未完成', value: $$.data.overdue.length + ' 项', group: ReviewGroup.Overdue })
        if (this.openGroup === ReviewGroup.Overdue) {
          this.taskDetails({ items: $$.data.overdue })
        }
      }.alignItems(HorizontalAlign.Start).frostedSurface()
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
    }.width('100%')
  }
}
