import type { Course, ScheduledTask, TimeRange } from '../model/PlannerModels';
import { formatDate, formatTime, MINUTE_MS } from '../logic/BeijingTime';
import { COURSE_COLOR_NAMES, courseSlot, timetableData } from '../logic/Timetable';
import type { TimetableData, TimetableDay, CoursePlacement, StudyPlacement, GridPlacement } from '../logic/Timetable';
import { Ui } from './PlannerControls';
import { PlannerPalette } from './TaskCountdownViews';

const DAY_NAMES: string[] = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
const HEADER_HEIGHT: number = 52;

export function courseColor(index: number = 0): Resource {
  const colors: Resource[] = [$r('app.color.course_0'), $r('app.color.course_1'), $r('app.color.course_2'),
    $r('app.color.course_3'), $r('app.color.course_4'), $r('app.color.course_5'), $r('app.color.course_6'),
    $r('app.color.course_7')];
  return colors[index] ?? colors[0];
}

export function courseAccent(index: number = 0): Resource {
  const colors: Resource[] = [$r('app.color.task_accent_0'), $r('app.color.task_accent_1'),
    $r('app.color.task_accent_2'), $r('app.color.task_accent_3'), $r('app.color.task_accent_4'),
    $r('app.color.task_accent_5'), $r('app.color.task_accent_6'), $r('app.color.task_accent_7')];
  return colors[index] ?? colors[0];
}

@Component
export struct CourseColorPicker {
  @Prop selected: number = 0;
  @Prop busy: boolean = false;
  onChoose: (index: number) => void = (): void => {};

  build() {
    PlannerPalette({ selected: this.selected, busy: this.busy, names: COURSE_COLOR_NAMES,
      swatch: (index: number): Resource => courseColor(index), lightSwatch: true,
      onChoose: (index: number): void => this.onChoose(index) })
  }
}

interface GridContent { data: TimetableData; }
interface DayContent { day: TimetableDay; data: TimetableData; index: number; }

@Component
export struct CourseTimetable {
  @Prop courses: Course[] = [];
  @Prop scheduled: ScheduledTask[] = [];
  @Prop nowMs: number = 0;
  @Prop preview: boolean = false;
  onStudy: (item: ScheduledTask) => void = (): void => {};
  onFree: (hour: TimeRange, period: TimeRange) => void = (): void => {};
  @Prop viewportHeight: number = 700;
  @Prop weekStart: number = 0;
  @Prop busy: boolean = false;
  onCreate: (range: TimeRange) => void = (): void => {};
  onEdit: (course: Course) => void = (): void => {};
  @State private areaWidth: number = 320;

  private hours(data: TimetableData): number[] {
    const hours: number[] = [];
    for (let hour = data.startHour; hour < data.endHour; hour++) {
      hours.push(hour);
    }
    return hours;
  }

  private hourHeight(): number {
    // Fit 08:00–22:00 below the week switcher and legend. Extra hours may scroll vertically.
    const controls = 58 + 52 + 3 * Ui.gap + HEADER_HEIGHT + 6;
    const wide = this.areaWidth >= 620;
    return Math.min(wide ? 52 : 44, Math.max(wide ? 31 : 33, Math.floor((this.viewportHeight - controls) / 14)));
  }

  private axisWidth(): number {
    return this.areaWidth >= 620 ? 52 : 40;
  }

  private tileWidth(item: GridPlacement): number {
    return (this.areaWidth - this.axisWidth() - 2) / DAY_NAMES.length / item.laneCount - 3;
  }

  private tileHeight(item: GridPlacement): number {
    const height = (item.end - item.start) * this.hourHeight() / 60;
    return height > 4 ? height - 2 : height;
  }

  private currentDay(date: number): boolean {
    const nowMinute = Math.floor((this.nowMs > 0 ? this.nowMs : Date.now()) / MINUTE_MS);
    return formatDate(date) === formatDate(nowMinute);
  }

  private dayKey(day: TimetableDay, data: TimetableData): string {
    return day.date + '/' + this.currentDay(day.date) + '/' + data.startHour + '/' + data.endHour + '/' + day.items.map((item: CoursePlacement): string =>
      item.course.id + '/' + item.course.name + '/' + item.start + '/' + item.end + '/' + item.course.location +
        '/' + item.course.teacher + '/' + item.course.colorIndex).join('|') + ':' + day.freeHours.join(',') +
      ':' + this.preview + ':' + day.study.map((item: StudyPlacement): string =>
        item.task.taskId + '/' + item.task.name + '/' + item.start + '/' + item.end + '/' + item.task.locked).join('|');
  }

  // A second, full-size tap target for very short or overlapping classes.
  private dayMenu(day: TimetableDay): MenuElement[] {
    const options: MenuElement[] = day.items.map((item: CoursePlacement): MenuElement => ({
      value: formatTime(item.start) + '–' + formatTime(item.end) + '  ' + item.course.name,
      action: (): void => this.onEdit(item.course)
    }));
    for (const slot of day.study) {
      options.push({ value: formatTime(slot.start) + '–' + formatTime(slot.end) + '  学习 · ' + slot.task.name,
        action: (): void => this.onStudy(slot.task) });
    }
    options.push({ value: '添加课程', action: (): void => this.onCreate(courseSlot(day.date, 480)) });
    if (!this.preview) {
      for (const hour of day.freeHours) {
        const start = day.date + hour * 60;
        options.push({ value: formatTime(start) + '–' + formatTime(start + 60) + '  空闲',
          action: (): void => this.onFree({ start: start, end: start + 60 }, courseSlot(day.date, hour * 60)) });
      }
    }
    return options;
  }

  private room(location: string): string {
    const place = location.split('（')[0].trim();
    if (place === '体育中心羽毛球馆') {
      return '球馆';
    }
    const code = place.match(/[A-Za-z]\d+-[A-Za-z]?\d+$/);
    return code === null ? (place || location) : (this.areaWidth < 620 ? code[0].split('-')[1] : code[0]);
  }

  private showRoom(item: CoursePlacement): boolean {
    return this.tileHeight(item) >= 52 && this.tileWidth(item) >= 32 && item.course.location !== '';
  }

  private showTime(item: CoursePlacement): boolean {
    return this.tileHeight(item) >= 72 && this.tileWidth(item) >= 86;
  }

  // Only compact labels on narrow tiles. Menus, editor and accessibility keep the full name.
  private tileTitle(item: CoursePlacement): string {
    if (this.tileWidth(item) >= 86 && this.tileHeight(item) >= 52) {
      return item.course.name;
    }
    const split = this.tileWidth(item) < 62 ? '\n' : '';
    switch (item.course.name) {
      case '计算机病毒与防治技术': return '病毒' + split + '防治';
      case '信息论与编码理论': return '信息论与编码';
      case '软件工程原理与应用 I': return '软件' + split + '工程 I';
      case '软件工程原理与应用课程设计': return this.tileWidth(item) >= 62 ? '软工课设' : this.tileHeight(item) < 48 ? '软工\n课设' : '软件\n工程\n课设';
      case '大学体育（四）': return '大学' + split + '体育';
      case '形势与政策（3）': return '形势与政策';
      case '马克思主义基本原理': return '马克思原理';
      case 'AI辅助可信编程': return 'AI可信编程';
      default: return item.course.name;
    }
  }

  private lineHeightFor(item: CoursePlacement): number {
    if (this.tileWidth(item) >= 62) {
      return 17;
    }
    return this.tileHeight(item) < 32 ? 12 : 14;
  }

  private titleLines(item: CoursePlacement): number {
    const space = this.tileHeight(item) - 2 - (this.showRoom(item) ? 14 : 0) - (this.showTime(item) ? 14 : 0);
    return Math.max(1, Math.floor(space / this.lineHeightFor(item)));
  }

  @Builder
  private courseBlock(item: CoursePlacement, origin: number) {
    Column() {
      Button({ type: ButtonType.Normal }) {
        Row() {
          Row().width(3).height('100%').backgroundColor(courseAccent(item.course.colorIndex))
          Column() {
            if (this.tileHeight(item) >= 16 && this.tileWidth(item) >= 13) {
              Text(this.tileTitle(item)).fontSize(this.tileWidth(item) >= 62 ? 14 : this.tileWidth(item) < 37 || this.tileHeight(item) < 32 ? 10.5 : 11.5)
                .lineHeight(this.lineHeightFor(item) + 'vp').maxFontScale(1.12)
                .fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
                .textAlign(TextAlign.Center).wordBreak(WordBreak.BREAK_ALL)
                .maxLines(this.titleLines(item)).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            if (this.showTime(item)) {
              Text(formatTime(item.start) + '–' + formatTime(item.end)).fontSize(11)
                .fontColor($r('app.color.muted')).lineHeight('14vp').maxFontScale(1.1).maxLines(1)
            }
            if (this.showRoom(item)) {
              Text(this.room(item.course.location)).fontSize(this.tileWidth(item) >= 62 ? 12 : 10)
                .fontColor($r('app.color.muted')).lineHeight('14vp').maxFontScale(1.1).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }.layoutWeight(1).height('100%').justifyContent(FlexAlign.Center).padding({ left: 2, right: 2 })
        }.width('100%').height('100%')
      }.width('100%').height(this.tileHeight(item)).padding(0).clip(true)
        .backgroundColor(courseColor(item.course.colorIndex)).borderRadius(this.tileWidth(item) >= 62 ? 10 : 8)
        .accessibilityText(item.course.name + '，' + formatDate(item.course.start) + ' ' +
          formatTime(item.course.start) + '至' + formatTime(item.course.end) + ' ' +
          item.course.location + ' ' + (item.course.teacher ?? '') + '，点击编辑')
        .enabled(!this.busy).onClick((): void => this.onEdit(item.course))
    }.width(100 / item.laneCount + '%').padding({ left: 1, right: 1 })
      .position({ x: 100 * item.lane / item.laneCount + '%',
        y: (item.start - origin) * this.hourHeight() / 60 + (this.tileHeight(item) > 4 ? 1 : 0) })
  }

  private studyTitle(item: StudyPlacement): string {
    const name = item.task.name;
    if (this.tileWidth(item) < 44 && this.tileHeight(item) >= (item.task.locked ? 42 : 30) &&
      /^[\u4e00-\u9fff]{4}$/.test(name)) {
      return name.slice(0, 2) + '\n' + name.slice(2);
    }
    return name;
  }

  @Builder
  private studyBlock(item: StudyPlacement, origin: number) {
    Column() {
      Button({ type: ButtonType.Normal }) {
        Column({ space: 1 }) {
          if (this.tileHeight(item) >= 15 && this.tileWidth(item) >= 12) {
            if (item.task.locked && this.tileHeight(item) >= 30) {
              Image($r('app.media.ui_lock')).width(11).height(11)
                .fillColor($r('app.color.on_accent')).accessibilityLevel('no')
            }
            Text(this.studyTitle(item)).fontSize(this.tileWidth(item) >= 62 ? 13 : 11).maxFontScale(1.12)
              .fontWeight(FontWeight.Medium).fontColor($r('app.color.on_accent')).textAlign(TextAlign.Center)
              .lineHeight('14vp').wordBreak(WordBreak.BREAK_ALL).textOverflow({ overflow: TextOverflow.Ellipsis })
              .maxLines(Math.max(1, Math.floor((this.tileHeight(item) - (item.task.locked ? 14 : 2)) / 14)))
          }
        }.width('100%').padding({ left: 1, right: 1 })
      }.width('100%').height(this.tileHeight(item)).padding(0).borderRadius(8)
        .backgroundColor($r('app.color.accent')).enabled(!this.busy)
        .accessibilityText((this.preview ? '预览，' : '') + '学习安排，' + item.task.name + '，' +
          formatDate(item.start) + ' ' + formatTime(item.start) + '至' + formatTime(item.end) +
          (item.task.locked ? '，已锁定' : '') + '，点击查看')
        .onClick((): void => this.onStudy(item.task))
    }.width(100 / item.laneCount + '%').padding({ left: 1, right: 1 })
      .position({ x: 100 * item.lane / item.laneCount + '%',
        y: (item.start - origin) * this.hourHeight() / 60 + (this.tileHeight(item) > 4 ? 1 : 0) })
  }

  @Builder
  private hourCell(day: TimetableDay, hour: number) {
    Button({ type: ButtonType.Normal }) {
      Row().width('100%').height('100%')
    }.width('100%').height(this.hourHeight()).padding(0).borderRadius(0)
      .border({ width: { top: 0.5 }, color: $r('app.color.hairline') })
      .backgroundColor(Color.Transparent).enabled(!this.busy)
      .accessibilityText(formatDate(day.date) + ' ' + hour + ' 点' +
        (day.freeHours.includes(hour) ? '，空闲一小时，安排任务或新增课程' : '，新增课程'))
      .onClick((event: ClickEvent): void => {
        const minute = Math.max(0, Math.min(59, Math.floor(event.y * 60 / this.hourHeight())));
        const period = courseSlot(day.date, hour * 60 + minute);
        if (day.freeHours.includes(hour)) {
          const start = day.date + hour * 60;
          this.onFree({ start: start, end: start + 60 }, period);
        } else {
          this.onCreate(period);
        }
      })
  }

  @Builder
  private dayColumn($$: DayContent) {
    Column() {
      Button({ type: ButtonType.Normal }) {
        Column({ space: 2 }) {
          Text(DAY_NAMES[$$.index]).fontSize(this.areaWidth >= 620 ? Ui.caption : 12).maxFontScale(1.15)
            .fontWeight(FontWeight.Medium).fontColor(this.currentDay($$.day.date) ?
              $r('app.color.warm') : $r('app.color.muted')).maxLines(1)
          Text(formatDate($$.day.date).slice(-2)).fontSize(Ui.caption).maxFontScale(1.15)
            .fontWeight(FontWeight.Bold).textAlign(TextAlign.Center).width(24).height(24).borderRadius(12)
            .fontColor(this.currentDay($$.day.date) ? $r('app.color.on_accent') : $r('app.color.ink'))
            .backgroundColor(this.currentDay($$.day.date) ? $r('app.color.warm') : Color.Transparent)
        }
      }.height(HEADER_HEIGHT).width('100%').padding(0).borderRadius(0).enabled(!this.busy)
        .backgroundColor(this.currentDay($$.day.date) ? $r('app.color.warm_soft') : $r('app.color.canvas'))
        .accessibilityText(formatDate($$.day.date) + DAY_NAMES[$$.index] + '，查看当天日程和空闲时段')
        .bindMenu(this.dayMenu($$.day), { title: formatDate($$.day.date) + '  ' + DAY_NAMES[$$.index],
          backgroundColor: $r('app.color.surface'), borderRadius: Ui.controlRadius })
      Stack({ alignContent: Alignment.TopStart }) {
        Column() {
          ForEach(this.hours($$.data), (hour: number) => {
            this.hourCell($$.day, hour)
          }, (hour: number): string => String(hour))
        }.width('100%')
        ForEach($$.day.study, (item: StudyPlacement) => {
          this.studyBlock(item, $$.day.date + $$.data.startHour * 60)
        }, (item: StudyPlacement): string => 'study/' + item.task.taskId + '/' + item.start + '/' + item.end)
        ForEach($$.day.items, (item: CoursePlacement) => {
          this.courseBlock(item, $$.day.date + $$.data.startHour * 60)
        }, (item: CoursePlacement): string => item.course.id + '/' + item.start + '/' + item.end)
      }.width('100%').height(($$.data.endHour - $$.data.startHour) * this.hourHeight()).clip(true)
        .backgroundColor(this.currentDay($$.day.date) ? $r('app.color.accent_soft') : Color.Transparent)
        .border({ width: { left: 0.5 }, color: $r('app.color.hairline') })
    }.layoutWeight(1)
  }

  @Builder
  private grid($$: GridContent) {
    Row() {
      Column() {
        Text('时间').fontSize(12).maxFontScale(1.15).fontColor($r('app.color.muted'))
          .height(HEADER_HEIGHT).width('100%').textAlign(TextAlign.Center).backgroundColor($r('app.color.canvas'))
        ForEach(this.hours($$.data), (hour: number) => {
          Column() {
            Text(formatTime(this.weekStart + hour * 60)).fontSize(this.areaWidth >= 620 ? 12 : 11)
              .maxFontScale(1.08).fontColor($r('app.color.muted')).maxLines(1).margin({ top: 3 })
          }.width('100%').height(this.hourHeight()).border({ width: { top: 0.5 }, color: $r('app.color.hairline') })
        }, (hour: number): string => String(hour))
      }.width(this.axisWidth())
      ForEach($$.data.days, (day: TimetableDay, index: number) => {
        this.dayColumn({ day: day, data: $$.data, index: index })
      }, (day: TimetableDay): string => this.dayKey(day, $$.data))
    }.alignItems(VerticalAlign.Top).width('100%').backgroundColor($r('app.color.surface'))
      .border({ width: 1, color: $r('app.color.line') }).borderRadius(Ui.cardRadius).clip(true)
  }

  build() {
    Column() {
      this.grid({ data: timetableData(this.courses, this.weekStart, this.scheduled, this.nowMs) })
    }.width('100%').onAreaChange((_old: Area, area: Area): void => { this.areaWidth = Number(area.width); })
  }
}
