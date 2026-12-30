import type { ActiveFocus, Course, FocusPlanState, FocusSegment, FocusStepItem, FocusTimerSettings, PlannerSnapshot, ScheduledTask, Task } from '../model/PlannerModels';
import { DAY_MINUTES, MINUTE_MS, WEEK_MINUTES, formatDate, formatTime, startOfBeijingWeek } from '../logic/BeijingTime';
import { DEFAULT_POMODORO_MINUTES, DEFAULT_WEEKLY_GOAL_MINUTES, WEEKLY_GOAL_PRESETS, focusElapsedMs, pomodoroProgress,
  studyStreakDays, suggestedRemaining, todaySummary, weeklyAnalytics, weeklyReview,
  weeklyReviewForWeek } from '../logic/Workbench';
import type { DailyStudyStat, PomodoroProgress, TaskStudyStat, TodaySummary, WeeklyAnalytics,
  WeeklyReview } from '../logic/Workbench';
import { ActionButton, ChoiceButton, PlannerField, SegmentedTabs, Ui, WeekSwitcher } from './PlannerControls';
import { QwenPanel } from './QwenPanel';
import { QwenRequest, weekTotals } from '../data/QwenService';
import { courseAccent, courseColor } from './CourseTimetable';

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

@Styles function solidCardSurface() {
  .width('100%').padding(Ui.pad).borderRadius(Ui.cardRadius).backgroundColor($r('app.color.glass_surface'))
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
interface TimelineEntry {
  key: string;
  start: number;
  end: number;
  course?: Course;
  study?: ScheduledTask;
}
interface TodayContent { data: TodaySummary; review: WeeklyReview; streak: number; }
interface ReviewContent { weekStart: number; data: WeeklyReview; analytics: WeeklyAnalytics; streak: number; }
interface DialContent { progress: number; complete: boolean; time: string; status: string; detail: string; }
interface FocusContent { focus: ActiveFocus; elapsedMs: number; pomodoro: PomodoroProgress; }
interface FocusTaskContent { task: Task; }

@Component
export struct TodayView {
  onAiPlan: () => void = (): void => {};
  onAiTask: () => void = (): void => {};
  onAiReview: () => void = (): void => {};
  @Prop snapshot: PlannerSnapshot = emptySnapshot();
  @Prop nowMs: number = 0;
  @Prop busy: boolean = false;
  @Prop viewportHeight: number = 700;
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

  private formatMonthDay(): string {
    const d = formatDate(Math.floor(this.nowMs / MINUTE_MS));
    return Number(d.slice(5, 7)) + '月' + Number(d.slice(8, 10)) + '日';
  }

  private focusHeroTask(data: TodaySummary): Task | undefined {
    const pending = this.snapshot.tasks.filter((task: Task): boolean => task.completedAt == null);
    if (this.snapshot.activeFocus !== null) {
      return pending.find((task: Task): boolean => task.id === this.snapshot.activeFocus?.taskId);
    }
    for (const item of data.scheduled) {
      if (item.end * MINUTE_MS > this.nowMs) {
        const match = pending.find((task: Task): boolean => task.id === item.taskId);
        if (match !== undefined) {
          return match;
        }
      }
    }
    for (const item of data.scheduled) {
      const match = pending.find((task: Task): boolean => task.id === item.taskId);
      if (match !== undefined) {
        return match;
      }
    }
    if (data.upcoming.length > 0) {
      return data.upcoming[0];
    }
    return pending[0];
  }

  private timelineEntries(data: TodaySummary): TimelineEntry[] {
    const entries: TimelineEntry[] = [];
    for (const course of data.courses) {
      entries.push({
        key: 'c/' + course.id + '/' + course.start + '/' + course.end + '/' + course.name + '/' + course.colorIndex,
        start: course.start, end: course.end, course: course
      });
    }
    for (const item of data.scheduled) {
      entries.push({
        key: 's/' + item.taskId + '/' + item.start + '/' + item.end + '/' + item.name + '/' + item.locked,
        start: item.start, end: item.end, study: item
      });
    }
    entries.sort((a: TimelineEntry, b: TimelineEntry): number => a.start - b.start || a.end - b.end);
    return entries;
  }

  @Builder
  private editorialHeader($$: TodayContent) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(this.weekday() + ' · ' + formatTime(Math.floor(this.nowMs / MINUTE_MS)) +
          ' · 今日 ' + ($$.data.courses.length + $$.data.scheduled.length) + ' 项安排')
          .fontSize(Ui.caption).fontColor($r('app.color.muted'))
        Text(this.formatMonthDay()).fontSize(26).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink')).fontFeature('"tnum" 1')
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Text('连续 ' + $$.streak + ' 天').fontSize(12).fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.accent')).padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .borderRadius(14).backgroundColor($r('app.color.accent_soft'))
    }.width('100%').alignItems(VerticalAlign.Bottom).padding({ top: 2, bottom: 2 })
  }

  @Builder
  private aiCommandBar() {
    Column({ space: 8 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
          Text('✦').fontSize(13).fontWeight(FontWeight.Bold).fontColor($r('app.color.on_accent'))
            .width(26).height(26).borderRadius(13).textAlign(TextAlign.Center)
            .backgroundColor($r('app.color.accent'))
          Text('告诉学程：如“周二下午安排物理作业”').fontSize(13).fontColor($r('app.color.muted'))
            .layoutWeight(1).textAlign(TextAlign.Start).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('AI 排程').fontSize(13).fontWeight(FontWeight.Bold).fontColor($r('app.color.accent'))
        }.width('100%').padding({ left: 10, right: 14, top: 9, bottom: 9 }).alignItems(VerticalAlign.Center)
      }.width('100%').padding(0).borderRadius(18).backgroundColor($r('app.color.surface'))
        .border({ width: 1, color: $r('app.color.glass_border') })
        .shadow({ radius: 8, color: $r('app.color.shadow'), offsetY: 2 })
        .enabled(!this.busy).onClick(this.onAiPlan)
      Row({ space: 8 }) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 5 }) {
            Image($r('app.media.ui_task')).width(14).height(14).fillColor($r('app.color.accent')).accessibilityLevel('no')
            Text('AI 一句话加任务').fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
          }.justifyContent(FlexAlign.Center).width('100%')
        }.layoutWeight(1).height(34).padding(0).borderRadius(12)
          .backgroundColor($r('app.color.accent_soft')).enabled(!this.busy).onClick(this.onAiTask)
        Button({ type: ButtonType.Normal }) {
          Row({ space: 5 }) {
            Image($r('app.media.ui_review')).width(14).height(14).fillColor($r('app.color.accent')).accessibilityLevel('no')
            Text('AI 学习复盘').fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
          }.justifyContent(FlexAlign.Center).width('100%')
        }.layoutWeight(1).height(34).padding(0).borderRadius(12)
          .backgroundColor($r('app.color.accent_soft')).enabled(!this.busy).onClick(this.onAiReview)
      }.width('100%')
    }.width('100%')
  }

  @Builder
  private bentoGrid($$: TodayContent) {
    Row({ space: 10 }) {
      // Left Hero Focus Card
      Column({ space: 10 }) {
        Row() {
          Text(this.snapshot.activeFocus !== null ? '正在专注' : '当下聚焦')
            .fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.header_hint')).layoutWeight(1)
          if (this.focusHeroTask($$.data) !== undefined) {
            Text(formatDate(this.focusHeroTask($$.data)?.deadline ?? 0).slice(5) + ' 截止')
              .fontSize(11).fontColor($r('app.color.header_ink'))
              .padding({ left: 7, right: 7, top: 3, bottom: 3 }).borderRadius(10)
              .backgroundColor($r('app.color.sidebar_selected'))
          }
        }.width('100%')
        Column({ space: 4 }) {
          Text(this.focusHeroTask($$.data)?.name ?? '今日暂无待办')
            .fontSize(17).fontWeight(FontWeight.Bold).fontColor($r('app.color.header_ink'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.focusHeroTask($$.data) !== undefined ?
            '需用时 ' + (this.focusHeroTask($$.data)?.remainingMinutes ?? this.focusHeroTask($$.data)?.durationMinutes ?? 60) + ' 分钟' :
            '添加一项任务开始规划').fontSize(12).fontColor($r('app.color.header_hint'))
        }.width('100%').alignItems(HorizontalAlign.Start).layoutWeight(1).justifyContent(FlexAlign.Center)
        Button(this.snapshot.activeFocus !== null ? '返回专注' :
          this.focusHeroTask($$.data) !== undefined ? '开始专注 ▶' : '新增任务', { type: ButtonType.Normal })
          .fontSize(13).fontWeight(FontWeight.Bold).fontColor($r('app.color.on_accent'))
          .backgroundColor($r('app.color.warm')).borderRadius(12)
          .width('100%').height(38).enabled(!this.busy)
          .onClick((): void => {
            if (this.snapshot.activeFocus !== null) {
              this.onOpenFocus();
            } else {
              const target = this.focusHeroTask($$.data);
              if (target !== undefined) {
                this.onSelectFocus(target.id);
              } else {
                this.onNewTask();
              }
            }
          })
      }.layoutWeight(1.25).height(this.wide ? 212 : 184).alignItems(HorizontalAlign.Start).heroSurface()

      // Right 2 Stacked Mini Cards
      Column({ space: 10 }) {
        Button({ type: ButtonType.Normal }) {
          Column({ space: 6 }) {
            Text('本周专注').fontSize(12).fontColor($r('app.color.muted'))
            Row({ space: 3 }) {
              Text($$.review.totalMs > 0 && $$.review.totalMs < MINUTE_MS ? '<1' :
                String(Math.floor($$.review.totalMs / MINUTE_MS)))
                .fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).fontFeature('"tnum" 1')
              Text('/ ' + (this.snapshot.weeklyGoalMinutes ?? DEFAULT_WEEKLY_GOAL_MINUTES) + ' 分')
                .fontSize(11).fontColor($r('app.color.muted')).margin({ bottom: 3 })
            }.alignItems(VerticalAlign.Bottom)
            Progress({ value: Math.min($$.review.totalMs / MINUTE_MS,
              this.snapshot.weeklyGoalMinutes ?? DEFAULT_WEEKLY_GOAL_MINUTES),
              total: this.snapshot.weeklyGoalMinutes ?? DEFAULT_WEEKLY_GOAL_MINUTES, type: ProgressType.Linear })
              .width('100%').color($r('app.color.accent')).backgroundColor($r('app.color.field')).style({ strokeWidth: 5 })
          }.width('100%').height('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 }).alignItems(HorizontalAlign.Start).justifyContent(FlexAlign.SpaceBetween)
        }.width('100%').layoutWeight(1).padding(0).borderRadius(Ui.cardRadius)
          .backgroundColor($r('app.color.surface')).border({ width: 1, color: $r('app.color.glass_border') })
          .shadow({ radius: 8, color: $r('app.color.shadow'), offsetY: 2 })
          .enabled(!this.busy).onClick(this.onReview)

        Button({ type: ButtonType.Normal }) {
          Column({ space: 4 }) {
            Row() {
              Text('近期截止').fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.warm')).layoutWeight(1)
              Text($$.data.upcoming.length + ' 项').fontSize(12).fontWeight(FontWeight.Bold).fontColor($r('app.color.warm'))
            }.width('100%')
            Text($$.data.upcoming.length > 0 ? $$.data.upcoming[0].name : '48h 内无截止')
              .fontSize(13).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text($$.data.upcoming.length > 0 ? formatDate($$.data.upcoming[0].deadline).slice(5) + ' ' +
              formatTime($$.data.upcoming[0].deadline) : '点击添加新任务')
              .fontSize(11).fontColor($r('app.color.muted'))
          }.width('100%').height('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 }).alignItems(HorizontalAlign.Start).justifyContent(FlexAlign.SpaceBetween)
        }.width('100%').layoutWeight(1).padding(0).borderRadius(Ui.cardRadius)
          .backgroundColor($r('app.color.warm_soft')).border({ width: 1, color: $r('app.color.glass_border') })
          .enabled(!this.busy).onClick((): void => {
            if ($$.data.upcoming.length > 0) {
              this.onTask($$.data.upcoming[0].id);
            } else {
              this.onNewTask();
            }
          })
      }.layoutWeight(1).height(this.wide ? 212 : 184)
    }.width('100%').alignItems(VerticalAlign.Top)
  }

  @Builder
  private timelineCard($$: TodayContent) {
    Column({ space: 10 }) {
      this.sectionHeader($r('app.media.ui_course'), '今日时间轴',
        $$.data.stale ? '更新计划' : '周课表', $$.data.stale ? this.onPlan : this.onCourses)
      if ($$.data.stale) {
        Text('课表或任务已更新，建议重新生成本周计划。').fontSize(12).fontColor($r('app.color.warm'))
          .padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(10)
          .backgroundColor($r('app.color.warm_soft')).width('100%')
      }
      if (this.timelineEntries($$.data).length === 0) {
        Column({ space: 10 }) {
          Text('今天暂无课程和学习安排').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text('去周课表让 AI 帮你规划本周学习时段，安排会自动同步到这里。')
            .fontSize(13).lineHeight(20).fontColor($r('app.color.muted'))
            .textAlign(this.wide ? TextAlign.Center : TextAlign.Start)
          ActionButton({ label: '去排程', primary: this.wide, locked: this.busy, onTap: this.onPlan })
        }.width('100%').alignItems(this.wide ? HorizontalAlign.Center : HorizontalAlign.Start)
          .justifyContent(FlexAlign.Center).padding({ top: this.wide ? 36 : 4, bottom: this.wide ? 36 : 4 })
      } else {
        Column({ space: 10 }) {
          ForEach(this.timelineEntries($$.data), (entry: TimelineEntry, index: number) => {
            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text(formatTime(entry.start)).fontSize(13).fontWeight(FontWeight.Bold)
                  .fontColor(entry.study !== undefined ? $r('app.color.accent') : $r('app.color.ink')).fontFeature('"tnum" 1')
                Text(formatTime(entry.end)).fontSize(11).fontColor($r('app.color.muted')).fontFeature('"tnum" 1')
              }.width(42).alignItems(HorizontalAlign.End).padding({ top: 4 })

              Column() {
                Row().width(9).height(9).borderRadius(5).margin({ top: 8 })
                  .backgroundColor(entry.course !== undefined ?
                    courseAccent(entry.course.colorIndex) : $r('app.color.accent'))
                if (index < this.timelineEntries($$.data).length - 1) {
                  Row().width(1.5).height(40).backgroundColor($r('app.color.line')).margin({ top: 4 })
                }
              }.alignItems(HorizontalAlign.Center)

              if (entry.course !== undefined) {
                Button({ type: ButtonType.Normal }) {
                  Row() {
                    Row().width(3.5).height(52).backgroundColor(courseAccent(entry.course.colorIndex))
                    Column({ space: 3 }) {
                      Row({ space: 6 }) {
                        Text(entry.course.name).fontSize(14).fontWeight(FontWeight.Bold)
                          .fontColor($r('app.color.ink')).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(this.courseStatus(entry.course)).fontSize(11).fontWeight(FontWeight.Medium)
                          .fontColor(this.courseStatus(entry.course) === '进行中' ? $r('app.color.success') : $r('app.color.muted'))
                      }.width('100%')
                      if ((entry.course.teacher ?? '') !== '' || entry.course.location !== '') {
                        Text([entry.course.teacher ?? '', entry.course.location].filter((s: string): boolean => s !== '').join(' · '))
                          .fontSize(12).fontColor($r('app.color.muted')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                    }.layoutWeight(1).padding({ left: 10, right: 10, top: 8, bottom: 8 }).alignItems(HorizontalAlign.Start)
                  }.width('100%')
                }.layoutWeight(1).padding(0).borderRadius(12).clip(true)
                  .backgroundColor(courseColor(entry.course.colorIndex)).enabled(!this.busy)
                  .onClick((): void => {
                    if (entry.course !== undefined) {
                      this.onCourse(entry.course);
                    }
                  })
              } else if (entry.study !== undefined) {
                Row({ space: 8 }) {
                  Column({ space: 3 }) {
                    Text('学习 · ' + entry.study.name).fontSize(14).fontWeight(FontWeight.Bold)
                      .fontColor($r('app.color.ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text((entry.study.end - entry.study.start) + ' 分钟' + (entry.study.locked ? ' · 已锁定' : ''))
                      .fontSize(12).fontColor($r('app.color.muted'))
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  Button(this.snapshot.activeFocus?.taskId === entry.study.taskId ? '查看' : '专注', { type: ButtonType.Normal })
                    .fontSize(12).fontWeight(FontWeight.Bold).fontColor($r('app.color.on_accent'))
                    .backgroundColor($r('app.color.accent')).borderRadius(10).height(32).padding({ left: 12, right: 12 })
                    .enabled(!this.busy && (this.snapshot.activeFocus === null || this.snapshot.activeFocus.taskId === entry.study.taskId))
                    .onClick((): void => {
                      if (entry.study !== undefined) {
                        this.onSelectFocus(entry.study.taskId);
                      }
                    })
                }.layoutWeight(1).padding({ left: 12, right: 10, top: 10, bottom: 10 })
                  .borderRadius(12).backgroundColor($r('app.color.accent_soft')).alignItems(VerticalAlign.Center)
              }
            }.width('100%').alignItems(VerticalAlign.Top)
          }, (entry: TimelineEntry): string => entry.key)
        }.width('100%')
      }
    }.alignItems(HorizontalAlign.Start).solidCardSurface().constraintSize({ minHeight: this.wideMiddleHeight() })
  }

  @Builder
  private recentCard($$: TodayContent) {
    Column({ space: 6 }) {
      this.sectionHeader($r('app.media.ui_task'), '近期任务', '新增任务', this.onNewTask)
      if (this.recentTasks($$.data).length === 0) {
        Column({ space: 10 }) {
          Text('未来 48 小时暂无到期任务').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text('添加一个作业或复习目标，倒数日卡片和排程会自动跟进。')
            .fontSize(13).lineHeight(20).fontColor($r('app.color.muted'))
            .textAlign(this.wide ? TextAlign.Center : TextAlign.Start)
          ActionButton({ label: '新增任务', primary: this.wide, showIcon: true, locked: this.busy, onTap: this.onNewTask })
        }.width('100%').alignItems(this.wide ? HorizontalAlign.Center : HorizontalAlign.Start)
          .justifyContent(FlexAlign.Center).padding({ top: this.wide ? 36 : 6, bottom: this.wide ? 36 : 6 })
      }
      ForEach(this.recentTasks($$.data), (item: TaskPreview) => {
        this.taskRow(item)
      }, (item: TaskPreview): string => taskKey(item.task) + '/' + item.dueSoon + '/' + item.unplanned +
        '/' + item.unplannedMinutes)
    }.alignItems(HorizontalAlign.Start).solidCardSurface().padding({ left: Ui.pad, right: Ui.pad, top: 8, bottom: 12 })
      .constraintSize({ minHeight: this.wideMiddleHeight() })
  }

  private wideMiddleHeight(): number {
    if (!this.wide) {
      return 0;
    }
    // Fill portrait tablet screens gracefully while staying compact on landscape tablets.
    return Math.max(260, Math.min(460, Math.floor(this.viewportHeight - 690)));
  }

  private dayCourseCount(dayStart: number): number {
    const dayEnd = dayStart + DAY_MINUTES;
    return this.snapshot.courses.filter((c: Course): boolean => c.start < dayEnd && c.end > dayStart).length;
  }

  @Builder
  private weekOverviewCard($$: TodayContent) {
    Column({ space: 12 }) {
      this.sectionHeader($r('app.media.ui_review'), '本周七日节奏', '查看复盘', this.onReview)
      Row({ space: 8 }) {
        ForEach(weeklyAnalytics(this.snapshot, $$.review,
          startOfBeijingWeek(Math.floor(this.nowMs / MINUTE_MS)), this.nowMs).days,
          (day: DailyStudyStat) => {
            Column({ space: 6 }) {
              Text('周' + day.label).fontSize(12)
                .fontWeight(day.isToday ? FontWeight.Bold : FontWeight.Medium)
                .fontColor(day.isToday ? $r('app.color.warm') : $r('app.color.muted'))
              Text(formatDate(day.date).slice(-2)).fontSize(15).fontWeight(FontWeight.Bold)
                .fontColor(day.isToday ? $r('app.color.on_accent') : $r('app.color.ink'))
                .width(30).height(30).borderRadius(15).textAlign(TextAlign.Center)
                .backgroundColor(day.isToday ? $r('app.color.warm') : Color.Transparent)
              Text(this.dayCourseCount(day.date) > 0 ? this.dayCourseCount(day.date) + ' 节课' : '无课')
                .fontSize(11).fontColor(this.dayCourseCount(day.date) > 0 ? $r('app.color.accent') : $r('app.color.muted'))
              Text(day.totalMs > 0 ? (day.totalMs < MINUTE_MS ? '<1 分' : Math.floor(day.totalMs / MINUTE_MS) + ' 分') : '0 分')
                .fontSize(11).fontWeight(day.totalMs > 0 ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(day.totalMs > 0 ? $r('app.color.success') : $r('app.color.muted'))
            }.layoutWeight(1).padding({ top: 10, bottom: 10, left: 4, right: 4 }).borderRadius(14)
              .backgroundColor(day.isToday ? $r('app.color.warm_soft') : $r('app.color.canvas'))
              .border({ width: 1, color: day.isToday ? $r('app.color.warm') : $r('app.color.hairline') })
              .alignItems(HorizontalAlign.Center)
              .onClick(this.onCourses)
          }, (day: DailyStudyStat): string => day.date + '/' + day.totalMs + '/' + day.isToday + '/' + this.dayCourseCount(day.date))
      }.width('100%')
    }.alignItems(HorizontalAlign.Start).solidCardSurface()
  }

  @Builder
  private content($$: TodayContent) {
    Column({ space: Ui.gap }) {
      this.editorialHeader({ data: $$.data, review: $$.review, streak: $$.streak })
      this.aiCommandBar()
      this.bentoGrid({ data: $$.data, review: $$.review, streak: $$.streak })
      if (this.wide) {
        Row({ space: Ui.gap }) {
          Column() {
            this.timelineCard({ data: $$.data, review: $$.review, streak: $$.streak })
          }.layoutWeight(1.15)
          Column() {
            this.recentCard({ data: $$.data, review: $$.review, streak: $$.streak })
          }.layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top)
        this.weekOverviewCard({ data: $$.data, review: $$.review, streak: $$.streak })
      } else {
        this.timelineCard({ data: $$.data, review: $$.review, streak: $$.streak })
        if (this.recentTasks($$.data).length > 0) {
          this.recentCard({ data: $$.data, review: $$.review, streak: $$.streak })
        }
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
  @Prop viewportHeight: number = 700;
  @Prop selectedTaskId: number = 0;
  @Prop settings: FocusTimerSettings = { pomodoroMode: true, pomodoroMinutes: DEFAULT_POMODORO_MINUTES };
  @Prop focusPlans: FocusPlanState[] = [];
  onSelectTask: (taskId: number) => void = (): void => {};
  onChangeTimer: (settings: FocusTimerSettings) => void = (): void => {};
  onNextRound: (sessionId: number) => void = (): void => {};
  onStart: (taskId: number) => void = (): void => {};
  onPause: (sessionId: number) => void = (): void => {};
  onResume: (sessionId: number) => void = (): void => {};
  onSettle: (sessionId: number, remainingMinutes?: number) => void = (): void => {};
  onSaveFocusPlan: (plan: FocusPlanState) => void = (): void => {};
  onNewTask: () => void = (): void => {};
  @State private widthVp: number = 340;
  @State private wide: boolean = false;
  @State private aiWaiting: boolean = false;
  @State private aiError: string = '';
  @State private addingStep: boolean = false;
  @State private newStepText: string = '';
  @State private settling: boolean = false;
  @State private settleSessionId: number = 0;
  @State private settleRemaining: string = '';
  @State private settleError: string = '';
  private qwen: QwenRequest = new QwenRequest();
  private aiGen: number = 0;

  aboutToDisappear(): void {
    this.cancelAi();
  }

  private cancelAi(): void {
    this.aiGen++;
    this.qwen.cancel();
    this.aiWaiting = false;
  }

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

  private todayFocusMs(): number {
    const nowMinute = Math.floor(this.nowMs / MINUTE_MS);
    const week = startOfBeijingWeek(nowMinute);
    const dayStartMs = (week + Math.floor((nowMinute - week) / DAY_MINUTES) * DAY_MINUTES) * MINUTE_MS;
    const dayEndMs = dayStartMs + DAY_MINUTES * MINUTE_MS;
    let total = 0;
    for (const seg of this.snapshot.focusSegments) {
      const start = Math.max(dayStartMs, seg.startMs);
      const end = Math.min(dayEndMs, seg.endMs ?? this.nowMs);
      if (end > start) {
        total += end - start;
      }
    }
    return total;
  }

  private selectedTask(): Task | undefined {
    const list = this.pending();
    if (this.snapshot.activeFocus !== null) {
      return list.find((task: Task): boolean => task.id === this.snapshot.activeFocus?.taskId);
    }
    const chosen = list.find((task: Task): boolean => task.id === this.selectedTaskId);
    if (chosen !== undefined) {
      return chosen;
    }
    const summary = todaySummary(this.snapshot, this.nowMs);
    for (const item of summary.scheduled) {
      const match = list.find((task: Task): boolean => task.id === item.taskId);
      if (match !== undefined) {
        return match;
      }
    }
    return list[0];
  }

  private taskMinutes(task: Task | undefined): number {
    if (task === undefined) {
      return DEFAULT_POMODORO_MINUTES;
    }
    const minutes = task.remainingMinutes ?? task.durationMinutes;
    return Math.max(1, Math.min(1440, minutes));
  }

  private planFor(taskId: number): FocusPlanState | undefined {
    return this.focusPlans.find((item: FocusPlanState): boolean => item.taskId === taskId);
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

  private async generateSteps(task: Task): Promise<void> {
    if (this.aiWaiting || this.busy) {
      return;
    }
    this.aiWaiting = true;
    this.aiError = '';
    const current = ++this.aiGen;
    const remaining = this.taskMinutes(task);
    try {
      const draft = await this.qwen.focusPlan(task.name, remaining, remaining);
      if (current !== this.aiGen) {
        return;
      }
      const steps: FocusStepItem[] = draft.steps.map((text: string, index: number): FocusStepItem => ({
        id: index + 1,
        text: text,
        done: false
      }));
      this.onSaveFocusPlan({ taskId: task.id, encouragement: draft.encouragement, steps: steps });
    } catch (error) {
      if (current === this.aiGen) {
        this.aiError = (error as Error).message || '未能生成专注步骤，请检查 AI 配置后重试。';
      }
    } finally {
      if (current === this.aiGen) {
        this.aiWaiting = false;
      }
    }
  }

  private toggleStep(taskId: number, stepId: number): void {
    const plan = this.planFor(taskId);
    if (plan === undefined) {
      return;
    }
    const nextSteps = plan.steps.map((step: FocusStepItem): FocusStepItem =>
      step.id === stepId ? { id: step.id, text: step.text, done: !step.done } : step);
    this.onSaveFocusPlan({ taskId: taskId, encouragement: plan.encouragement, steps: nextSteps });
  }

  private addManualStep(taskId: number): void {
    const text = this.newStepText.trim();
    if (text === '') {
      return;
    }
    const current = this.planFor(taskId);
    const existing = current?.steps ?? [];
    if (existing.length >= 8) {
      this.aiError = '最多添加 8 个步骤，保持轻巧更容易完成。';
      return;
    }
    let maxId = 0;
    for (const step of existing) {
      if (step.id > maxId) {
        maxId = step.id;
      }
    }
    const nextSteps = existing.concat([{ id: maxId + 1, text: text.slice(0, 48), done: false }]);
    this.onSaveFocusPlan({ taskId: taskId, encouragement: current?.encouragement ?? '', steps: nextSteps });
    this.newStepText = '';
    this.addingStep = false;
    this.aiError = '';
  }

  private openSettlement(focus: ActiveFocus, elapsedMs: number): void {
    const suggested = suggestedRemaining(focus.initialRemaining, elapsedMs);
    this.settleSessionId = focus.id;
    this.settleRemaining = String(Math.max(1, suggested));
    this.settleError = '';
    this.settling = true;
  }

  private submitProgress(focusId: number): void {
    const raw = this.settleRemaining.trim();
    if (!/^\d+$/.test(raw)) {
      this.settleError = '请输入 1～1440 的整数分钟，或直接点「标记任务已完成」。';
      return;
    }
    const value = Number(raw);
    if (value < 1 || value > 1440) {
      this.settleError = '剩余耗时需在 1～1440 分钟之间。';
      return;
    }
    this.settling = false;
    this.settleError = '';
    this.onSettle(focusId, value);
  }

  @Builder
  private topBadge(rightText: string) {
    Row({ space: 8 }) {
      Text(this.todayFocusMs() > 0 ? '今日已专注 ' + elapsedLabel(this.todayFocusMs()) : '今日专注刚起步')
        .fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
        .padding({ left: 10, right: 10, top: 5, bottom: 5 }).borderRadius(12)
        .backgroundColor($r('app.color.accent_soft'))
      Blank()
      if (rightText !== '') {
        Text(rightText).fontSize(12).fontColor($r('app.color.muted'))
      }
    }.width('100%').alignItems(VerticalAlign.Center)
  }

  @Builder
  private modeSelector() {
    Column() {
      SegmentedTabs({ labels: ['任务倒计时', '自由计时'], selectedIndex: this.timer().pomodoroMode ? 0 : 1,
        locked: this.timerLocked(),
        onSelect: (index: number): void => {
          if (!this.timerLocked()) {
            const minutes = this.snapshot.activeFocus !== null ?
              this.snapshot.activeFocus.initialRemaining : this.taskMinutes(this.selectedTask());
            this.onChangeTimer({ pomodoroMode: index === 0, pomodoroMinutes: minutes });
          }
        } })
    }.width('100%').constraintSize({ maxWidth: 330 })
  }

  private activeStatusText(focus: ActiveFocus, pomodoro: PomodoroProgress): string {
    if (!this.timer().pomodoroMode) {
      return focus.paused ? '已暂停' : '自由专注中';
    }
    if (pomodoro.completed) {
      return '预计时长已完成';
    }
    return focus.paused ? '已暂停' : '专注倒计时';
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
    const limit = this.snapshot.activeFocus ? (this.wide ? 276 : 232) : (this.wide ? 232 : 188);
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
          .maxFontSize($$.time.length > 5 ? 36 : 50).minFontSize(16).maxLines(1)
          .width('100%').textAlign(TextAlign.Center).fontFeature('"tnum" 1')
        if ($$.detail !== '') {
          Text($$.detail).fontSize(Ui.caption).fontColor($r('app.color.muted')).textAlign(TextAlign.Center)
        }
      }.width('78%').alignItems(HorizontalAlign.Center)
    }.width(this.diameter()).height(this.diameter()).accessibilityGroup(true)
      .accessibilityText($$.status + '，' + (this.timer().pomodoroMode ? '倒计时剩余 ' : '已学习 ') + $$.time + '，' + $$.detail)
  }

  private doneStepsCount(plan: FocusPlanState | undefined): number {
    if (plan === undefined) {
      return 0;
    }
    return plan.steps.filter((step: FocusStepItem): boolean => step.done).length;
  }

  @Builder
  private stepsCard($$: FocusTaskContent) {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Image($r('app.media.ui_task')).width(17).height(17).fillColor($r('app.color.accent')).accessibilityLevel('no')
        Text('本轮专注步骤').fontSize(Ui.body).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        if ((this.planFor($$.task.id)?.steps.length ?? 0) > 0) {
          Text(this.doneStepsCount(this.planFor($$.task.id)) + '/' + (this.planFor($$.task.id)?.steps.length ?? 0))
            .fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.success'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 }).borderRadius(10)
            .backgroundColor($r('app.color.scheduled_surface'))
        }
        Blank()
        if (!this.aiWaiting) {
          ActionButton({ label: (this.planFor($$.task.id)?.steps.length ?? 0) > 0 ? '重新拆解' : 'AI 拆解',
            primary: (this.planFor($$.task.id)?.steps.length ?? 0) === 0, locked: this.busy,
            onTap: (): void => { this.generateSteps($$.task); } })
        }
      }.width('100%').alignItems(VerticalAlign.Center)

      if (this.aiWaiting) {
        Row({ space: 8 }) {
          LoadingProgress().width(20).height(20).color($r('app.color.accent'))
          Text('正在为你拆解本轮微步骤…').fontSize(Ui.caption).fontColor($r('app.color.muted'))
          Blank()
          ActionButton({ label: '取消', onTap: (): void => this.cancelAi() })
        }.width('100%').alignItems(VerticalAlign.Center)
      }

      if (this.aiError !== '') {
        Text(this.aiError).fontSize(Ui.caption).fontColor($r('app.color.danger'))
      }

      if ((this.planFor($$.task.id)?.encouragement ?? '') !== '') {
        Row({ space: 8 }) {
          Row().width(3).height(18).borderRadius(2).backgroundColor($r('app.color.success'))
          Text(this.planFor($$.task.id)?.encouragement ?? '')
            .fontSize(13).fontWeight(FontWeight.Medium).lineHeight(20)
            .fontColor($r('app.color.success')).layoutWeight(1)
        }.width('100%').padding({ left: 10, right: 12, top: 8, bottom: 8 })
          .backgroundColor($r('app.color.scheduled_surface')).borderRadius(Ui.controlRadius)
          .alignItems(VerticalAlign.Center)
      }

      if ((this.planFor($$.task.id)?.steps.length ?? 0) > 0) {
        Column({ space: 6 }) {
          ForEach(this.planFor($$.task.id)?.steps ?? [], (step: FocusStepItem) => {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 10 }) {
                Row() {
                  if (step.done) {
                    Text('✓').fontSize(13).fontWeight(FontWeight.Bold).fontColor($r('app.color.on_accent'))
                  }
                }.width(22).height(22).borderRadius(6).justifyContent(FlexAlign.Center)
                  .backgroundColor(step.done ? $r('app.color.success') : $r('app.color.surface'))
                  .border({ width: 1.5, color: step.done ? $r('app.color.success') : $r('app.color.line') })
                Text(step.text).fontSize(14).lineHeight(20).layoutWeight(1).textAlign(TextAlign.Start)
                  .fontColor(step.done ? $r('app.color.muted') : $r('app.color.ink'))
                  .decoration({ type: step.done ? TextDecorationType.LineThrough : TextDecorationType.None })
              }.width('100%').padding({ left: 10, right: 10, top: 9, bottom: 9 }).alignItems(VerticalAlign.Center)
            }.width('100%').padding(0).borderRadius(Ui.controlRadius)
              .backgroundColor(step.done ? $r('app.color.field') : $r('app.color.accent_soft'))
              .accessibilityText((step.done ? '已完成，' : '未完成，') + step.text + '，点击切换')
              .enabled(!this.busy).onClick((): void => this.toggleStep($$.task.id, step.id))
          }, (step: FocusStepItem): string => $$.task.id + '/' + step.id + '/' + step.done + '/' + step.text)
        }.width('100%')
      } else if (!this.aiWaiting) {
        Text('点「AI 拆解」，把「' + $$.task.name + '」拆成这轮能立刻动手的 3～4 个小步。')
          .fontSize(Ui.caption).lineHeight(20).fontColor($r('app.color.muted'))
      }

      if (this.addingStep) {
        Row({ space: 8 }) {
          TextInput({ text: this.newStepText, placeholder: '输入一步具体行动' })
            .maxLength(48).fontSize(14).height(42).layoutWeight(1)
            .fontColor($r('app.color.ink')).placeholderColor($r('app.color.muted'))
            .backgroundColor($r('app.color.field')).borderRadius(Ui.controlRadius)
            .onChange((value: string): void => { this.newStepText = value; })
            .onSubmit((): void => this.addManualStep($$.task.id))
          ActionButton({ label: '添加', primary: true, locked: !this.newStepText.trim(),
            onTap: (): void => this.addManualStep($$.task.id) })
          ActionButton({ label: '取消', subdued: true,
            onTap: (): void => { this.addingStep = false; this.newStepText = ''; } })
        }.width('100%')
      } else {
        ActionButton({ label: '手动加一步', showIcon: true, subdued: true, locked: this.busy,
          onTap: (): void => { this.addingStep = true; } })
      }
    }.alignItems(HorizontalAlign.Start).solidCardSurface()
  }

  @Builder
  private settlementBox($$: FocusContent) {
    Column({ space: 12 }) {
      Row() {
        Text('结束本次专注').fontSize(Ui.body).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).layoutWeight(1)
        ActionButton({ label: '继续专注', subdued: true, locked: this.busy,
          onTap: (): void => { this.settling = false; } })
      }.width('100%')
      Text('辛苦啦！本次专注了 ' + elapsedLabel($$.elapsedMs) +
        ((this.planFor($$.focus.taskId)?.steps.length ?? 0) > 0 ?
          '，完成了 ' + this.doneStepsCount(this.planFor($$.focus.taskId)) + '/' +
            (this.planFor($$.focus.taskId)?.steps.length ?? 0) + ' 个小步骤' : '') + '。')
        .fontSize(14).lineHeight(21).fontColor($r('app.color.success')).width('100%')
        .padding({ left: 12, right: 12, top: 10, bottom: 10 })
        .backgroundColor($r('app.color.scheduled_surface')).borderRadius(Ui.controlRadius)
      PlannerField({ label: '更新任务剩余耗时（分钟）', value: this.settleRemaining,
        hint: '系统建议 ' + Math.max(1, suggestedRemaining($$.focus.initialRemaining, $$.elapsedMs)) + ' 分钟',
        error: this.settleError, numeric: true, locked: this.busy,
        onValueChange: (value: string): void => { this.settleRemaining = value; this.settleError = ''; } })
      Column({ space: 8 }) {
        Button('标记任务已完成', { type: ButtonType.Normal })
          .fontSize(Ui.body).fontWeight(FontWeight.Bold).fontColor($r('app.color.on_accent'))
          .backgroundColor($r('app.color.success')).borderRadius(Ui.controlRadius)
          .constraintSize({ minHeight: 48 }).width('100%').enabled(!this.busy)
          .onClick((): void => {
            this.settling = false;
            this.onSettle($$.focus.id, 0);
          })
        Button('保存剩余耗时并结束', { type: ButtonType.Normal })
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
          .backgroundColor($r('app.color.accent_soft')).borderRadius(Ui.controlRadius)
          .constraintSize({ minHeight: 46 }).width('100%').enabled(!this.busy)
          .onClick((): void => this.submitProgress($$.focus.id))
      }.width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14)
      .backgroundColor($r('app.color.surface')).borderRadius(Ui.controlRadius)
      .border({ width: 1, color: $r('app.color.line') })
  }

  @Builder
  private active($$: FocusContent) {
    Column({ space: 16 }) {
      this.topBadge('预计 ' + $$.focus.initialRemaining + ' 分钟')
      this.modeSelector()
      Text(this.taskName($$.focus.taskId)).fontSize(Ui.title).fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink')).textAlign(TextAlign.Center)
      this.dial({ progress: this.ringProgress($$.pomodoro, $$.elapsedMs),
        complete: this.timer().pomodoroMode && $$.pomodoro.completed,
        time: this.timer().pomodoroMode ? countdownLabel($$.pomodoro.remainingMs) : timerLabel($$.elapsedMs),
        status: this.activeStatusText($$.focus, $$.pomodoro),
        detail: this.timer().pomodoroMode ? '已专注 ' + elapsedLabel($$.elapsedMs) : '' })
      if (this.settling && this.settleSessionId === $$.focus.id) {
        this.settlementBox($$)
      } else {
        Column({ space: 8 }) {
          if (this.timer().pomodoroMode && $$.pomodoro.completed) {
            ChoiceButton({ label: '延长一轮 · ' + this.timer().pomodoroMinutes + ' 分钟', primary: true, locked: this.busy,
              onTap: (): void => this.onNextRound($$.focus.id) })
          }
          Row({ space: 10 }) {
            Button($$.focus.paused ? '继续专注' : '暂停专注', { type: ButtonType.Normal })
              .fontSize(Ui.body).fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.on_accent')).backgroundColor($r('app.color.accent'))
              .borderRadius(24).constraintSize({ minHeight: 46 }).layoutWeight(1.3)
              .enabled(!this.busy).onClick((): void => {
                if ($$.focus.paused) { this.onResume($$.focus.id); } else { this.onPause($$.focus.id); }
              })
            Button('结束专注', { type: ButtonType.Normal })
              .fontSize(Ui.body).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink')).backgroundColor($r('app.color.surface'))
              .border({ width: 1, color: $r('app.color.line') })
              .borderRadius(24).constraintSize({ minHeight: 46 }).layoutWeight(1)
              .enabled(!this.busy).onClick((): void => this.openSettlement($$.focus, $$.elapsedMs))
          }.width('100%')
        }.width('100%').constraintSize({ maxWidth: 320 })
      }
    }.alignItems(HorizontalAlign.Center).width('100%').padding({ top: 4, bottom: 8 })
  }

  @Builder
  private readyDial() {
    Column({ space: 14 }) {
      this.topBadge(this.selectedTask() !== undefined ?
        '需用时 ' + this.taskMinutes(this.selectedTask()) + ' 分钟' : '')
      this.modeSelector()
      Text(this.selectedTask()?.name ?? '请先添加学习任务').fontSize(Ui.title).fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink')).textAlign(TextAlign.Center)
      this.dial({ progress: 0, complete: false,
        time: this.timer().pomodoroMode ?
          countdownLabel(this.taskMinutes(this.selectedTask()) * MINUTE_MS) : timerLabel(0),
        status: this.selectedTask() !== undefined ? '预计完成所需时间' : '未选任务', detail: '' })
      Button('开始专注', { type: ButtonType.Normal })
        .fontSize(Ui.body).fontWeight(FontWeight.Bold)
        .fontColor(this.selectedTask() !== undefined ? $r('app.color.on_accent') : $r('app.color.muted'))
        .backgroundColor(this.selectedTask() !== undefined ? $r('app.color.accent') : $r('app.color.field'))
        .borderRadius(24).constraintSize({ minHeight: 48, maxWidth: 240 }).width('100%')
        .enabled(!this.busy && this.selectedTask() !== undefined)
        .onClick((): void => {
          const selected = this.selectedTask();
          if (selected !== undefined) {
            this.onStart(selected.id);
          }
        })
    }.alignItems(HorizontalAlign.Center).width('100%').padding({ top: 4, bottom: 8 })
  }

  @Builder
  private taskList() {
    Column({ space: Ui.gap }) {
      Text('切换学习任务').fontSize(Ui.title).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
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
            Text(formatDate(task.deadline) + ' 截止 · 剩 ' + (task.remainingMinutes ?? task.durationMinutes) + ' 分钟')
              .fontSize(Ui.caption).fontColor($r('app.color.muted'))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Button(this.selectedTask()?.id === task.id ? '已选' : '选择', { type: ButtonType.Normal })
            .fontSize(14).fontWeight(FontWeight.Medium)
            .borderRadius(Ui.controlRadius).constraintSize({ minHeight: Ui.touch })
            .backgroundColor(this.selectedTask()?.id === task.id ? $r('app.color.accent_soft') : $r('app.color.field'))
            .fontColor($r('app.color.accent'))
            .accessibilityText((this.selectedTask()?.id === task.id ? '已选择，' : '选择，') + task.name)
            .enabled(!this.busy).onClick((): void => {
              this.cancelAi();
              this.aiError = '';
              this.addingStep = false;
              this.newStepText = '';
              this.onSelectTask(task.id);
            })
        }.width('100%')
      }, taskKey)
    }.alignItems(HorizontalAlign.Start).solidCardSurface()
  }

  build() {
    Column({ space: Ui.gap }) {
      if (this.snapshot.activeFocus !== null) {
        this.active({
          focus: this.snapshot.activeFocus,
          elapsedMs: this.elapsed(this.snapshot.activeFocus),
          pomodoro: this.pomodoroState(this.snapshot.activeFocus)
        })
        if (this.selectedTask() !== undefined) {
          this.stepsCard({ task: this.selectedTask() as Task })
        }
      } else if (this.wide) {
        Row({ space: Ui.gap }) {
          Column({ space: Ui.gap }) {
            this.readyDial()
            if (this.selectedTask() !== undefined) {
              this.stepsCard({ task: this.selectedTask() as Task })
            }
          }.layoutWeight(1)
          Column() { this.taskList() }.layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top)
      } else {
        this.readyDial()
        if (this.selectedTask() !== undefined) {
          this.stepsCard({ task: this.selectedTask() as Task })
        }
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

enum ReviewGroup { None, Completed, Incomplete }

interface ReviewMetric { title: string; value: string; group: ReviewGroup; }
interface ReviewTasks { items: Task[]; emptyText: string; }
interface ReviewSegments { items: FocusSegment[]; emptyText: string; }

@Component
export struct ReviewView {
  @Prop openAi: boolean = false;
  @Prop snapshot: PlannerSnapshot = emptySnapshot();
  @Prop nowMs: number = 0;
  @Prop busy: boolean = false;
  @Prop viewportHeight: number = 700;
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

  private incompleteTasks(weekStart: number): Task[] {
    const weekEnd = weekStart + WEEK_MINUTES;
    return this.snapshot.tasks
      .filter((task: Task): boolean =>
        task.completedAt == null && task.deadline >= weekStart && task.deadline < weekEnd)
      .sort((a: Task, b: Task): number => a.deadline - b.deadline || b.priority - a.priority || a.id - b.id);
  }

  @Builder
  private summaryButton($$: ReviewMetric) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Text($$.title).fontSize(Ui.body).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          .layoutWeight(1).textAlign(TextAlign.Start)
        Text($$.value).fontSize(16).fontWeight(FontWeight.Bold)
          .fontColor($$.group === ReviewGroup.Incomplete ?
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
      Text($$.emptyText).fontSize(14).fontColor($r('app.color.muted')).padding({ left: 6, top: 4, bottom: 4 })
    }
    ForEach($$.items, (task: Task) => {
      Row({ space: 8 }) {
        Column({ space: 4 }) {
          Text(task.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text(formatDate(task.deadline) + ' 截止' + (task.completedAt != null ?
            ' · ' + dateTime(Math.floor(task.completedAt / MINUTE_MS)) + ' 完成' :
            (task.deadline * MINUTE_MS <= this.nowMs ? ' · 已超期' : '')))
            .fontSize(14).fontColor(task.completedAt == null && task.deadline * MINUTE_MS <= this.nowMs ?
              $r('app.color.warning') : $r('app.color.muted'))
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
        }.alignItems(HorizontalAlign.Start).solidCardSurface()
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
    }.alignItems(HorizontalAlign.Start).solidCardSurface()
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
    }.alignItems(HorizontalAlign.Start).solidCardSurface()
  }

  @Builder
  private details($$: ReviewContent) {
    Column({ space: 4 }) {
      Text('复盘明细').fontSize(Ui.title).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        .margin({ bottom: 4 })
      this.summaryButton({
        title: '已完成',
        value: $$.data.completed.length + ' 项',
        group: ReviewGroup.Completed
      })
      if (this.openGroup === ReviewGroup.Completed) {
        this.taskDetails({ items: $$.data.completed, emptyText: '该周暂无已完成任务。' })
      }
      Divider().color($r('app.color.line'))
      this.summaryButton({
        title: '未完成',
        value: this.incompleteTasks($$.weekStart).length + ' 项',
        group: ReviewGroup.Incomplete
      })
      if (this.openGroup === ReviewGroup.Incomplete) {
        this.taskDetails({ items: this.incompleteTasks($$.weekStart), emptyText: '该周暂无未完成任务。' })
      }
    }.alignItems(HorizontalAlign.Start).solidCardSurface()
  }

  @Builder
  private content($$: ReviewContent) {
    Column({ space: Ui.gap }) {
      WeekSwitcher({ weekStart: $$.weekStart, caption: this.weekOffset === 0 ? '本周' : '历史周',
        busy: this.busy, disableNext: this.weekOffset === 0,
        onMove: (delta: number): void => this.moveReviewWeek(delta),
        onToday: (): void => this.moveReviewWeek(-this.weekOffset) })
      this.goalAndStreakCard({ weekStart: $$.weekStart, data: $$.data, analytics: $$.analytics, streak: $$.streak })
      QwenPanel({ reviewMode: true, initiallyExpanded: this.openAi, locked: this.busy, weekStart: $$.weekStart,
        totals: weekTotals($$.weekStart, Math.floor(this.nowMs / MINUTE_MS), this.goalMinutes(),
          $$.streak, $$.data, $$.analytics) })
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
