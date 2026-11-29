import type { Course, TimeRange } from '../model/PlannerModels';
import { formatDate, formatTime, currentMinute } from '../logic/BeijingTime';
import { COURSE_COLOR_NAMES, courseSlot, timetableData } from '../logic/Timetable';
import type { TimetableData, TimetableDay, CoursePlacement } from '../logic/Timetable';

const DAY_NAMES: string[] = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
const HALF_HOUR_HEIGHT: number = 44;

export function courseColor(index: number = 0): Resource {
  const colors: Resource[] = [$r('app.color.course_0'), $r('app.color.course_1'), $r('app.color.course_2'),
    $r('app.color.course_3'), $r('app.color.course_4'), $r('app.color.course_5'), $r('app.color.course_6'),
    $r('app.color.course_7')];
  return colors[index] ?? colors[0];
}

@Component
export struct CourseColorPicker {
  @Prop selected: number = 0;
  @Prop busy: boolean = false;
  onChoose: (index: number) => void = (): void => {};

  build() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(COURSE_COLOR_NAMES, (name: string, index: number) => {
        Button({ type: ButtonType.Circle }) {
          Text(this.selected === index ? '✓' : '').fontSize(18).fontColor($r('app.color.ink'))
        }.width(44).height(44).margin({ right: 4, bottom: 4 }).backgroundColor(courseColor(index))
          .border({ width: this.selected === index ? 2 : 1,
            color: this.selected === index ? $r('app.color.accent') : $r('app.color.line') })
          .accessibilityText(name + (this.selected === index ? '，已选择' : ''))
          .enabled(!this.busy).onClick((): void => this.onChoose(index))
      }, (name: string): string => name)
    }.width('100%')
  }
}

interface GridContent { data: TimetableData; }
interface DayContent { day: TimetableDay; data: TimetableData; index: number; }

@Component
export struct CourseTimetable {
  @Prop courses: Course[] = [];
  @Prop weekStart: number = 0;
  @Prop busy: boolean = false;
  onCreate: (range: TimeRange) => void = (): void => {};
  onEdit: (course: Course) => void = (): void => {};
  @State private areaWidth: number = 320;

  private ticks(data: TimetableData): number[] {
    const ticks: number[] = [];
    for (let minute = data.startHour * 60; minute < data.endHour * 60; minute += 30) {
      ticks.push(minute);
    }
    return ticks;
  }

  private dayWidth(data: TimetableData): number {
    let lanes = 1;
    for (const day of data.days) {
      for (const item of day.items) {
        lanes = Math.max(lanes, item.laneCount);
      }
    }
    return Math.max(112, lanes * 64, (this.areaWidth - 48) / 7);
  }

  private currentDay(date: number): boolean {
    return formatDate(date) === formatDate(currentMinute());
  }

  private dayKey(day: TimetableDay, data: TimetableData): string {
    return day.date + '/' + data.startHour + '/' + data.endHour + '/' + day.items.map((item: CoursePlacement): string =>
      item.course.id + '/' + item.course.name + '/' + item.start + '/' + item.end + '/' + item.course.location +
        '/' + item.course.teacher + '/' + item.course.colorIndex).join('|');
  }

  @Builder
  private dayColumn($$: DayContent) {
    Column({ space: 0 }) {
      Column({ space: 4 }) {
        Text(DAY_NAMES[$$.index]).fontSize(15).fontWeight(FontWeight.Bold)
          .fontColor(this.currentDay($$.day.date) ? $r('app.color.accent') : $r('app.color.ink'))
        Text(formatDate($$.day.date).substring(5)).fontSize(12).fontColor($r('app.color.muted'))
      }.height(58).width('100%').justifyContent(FlexAlign.Center)
        .backgroundColor(this.currentDay($$.day.date) ? $r('app.color.field') : $r('app.color.surface'))
      Stack({ alignContent: Alignment.TopStart }) {
        Column({ space: 0 }) {
          ForEach(this.ticks($$.data), (minute: number) => {
            Button({ type: ButtonType.Normal }) {
              Row().width('100%').height(HALF_HOUR_HEIGHT)
                .border({ width: { top: minute % 60 === 0 ? 1 : 0.5 }, color: $r('app.color.line') })
            }.width('100%').height(HALF_HOUR_HEIGHT).borderRadius(0)
              .backgroundColor($r('app.color.canvas')).enabled(!this.busy)
              .accessibilityText(formatDate($$.day.date) + ' ' + formatTime($$.day.date + minute) + ' 新增课程')
              .onClick((): void => this.onCreate(courseSlot($$.day.date, minute)))
          }, (minute: number): string => String(minute))
        }.width('100%')
        ForEach($$.day.items, (item: CoursePlacement) => {
          Button({ type: ButtonType.Normal }) {
            Column({ space: 3 }) {
              Text(item.course.name).fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
                .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
              if (item.end - item.start >= 45) {
                Text(formatTime(item.course.start) + '–' + formatTime(item.course.end))
                  .fontSize(12).fontColor($r('app.color.ink')).maxLines(2)
              }
              if (item.end - item.start >= 90 && item.course.location !== '') {
                Text(item.course.location).fontSize(12).fontColor($r('app.color.ink')).maxLines(2)
              }
              if (item.end - item.start >= 120 && item.course.teacher !== undefined && item.course.teacher !== '') {
                Text(item.course.teacher).fontSize(12).fontColor($r('app.color.ink')).maxLines(1)
              }
            }.width('100%').alignItems(HorizontalAlign.Start).padding(6)
          }.width(this.dayWidth($$.data) / item.laneCount - 4)
            .height(Math.max(8, (item.end - item.start) / 30 * HALF_HOUR_HEIGHT - 2))
            .backgroundColor(courseColor(item.course.colorIndex)).borderRadius(8).enabled(!this.busy)
            .position({ x: item.lane * this.dayWidth($$.data) / item.laneCount + 2,
              y: (item.start - $$.day.date - $$.data.startHour * 60) / 30 * HALF_HOUR_HEIGHT + 1 })
            .accessibilityText(item.course.name + '，' + formatDate(item.course.start) + ' ' +
              formatTime(item.course.start) + '至' + formatTime(item.course.end) + '，点击编辑')
            .onClick((): void => this.onEdit(item.course))
        }, (item: CoursePlacement): string => item.course.id + '/' + item.course.name + '/' + item.start + '/' +
          item.end + '/' + item.course.teacher + '/' + item.course.colorIndex + '/' + item.course.location +
          '/' + item.lane + '/' + item.laneCount)
      }.width('100%').height(($$.data.endHour - $$.data.startHour) * 2 * HALF_HOUR_HEIGHT).clip(true)
    }.width(this.dayWidth($$.data)).border({ width: { right: 1 }, color: $r('app.color.line') })
  }

  @Builder
  private grid($$: GridContent) {
    Row({ space: 0 }) {
      Column({ space: 0 }) {
        Text('时间').fontSize(12).fontColor($r('app.color.muted')).height(58).width('100%').textAlign(TextAlign.Center)
        ForEach(this.ticks($$.data), (minute: number) => {
          Text(minute % 60 === 0 ? formatTime(this.weekStart + minute) : '')
            .fontSize(12).fontColor($r('app.color.muted')).height(HALF_HOUR_HEIGHT).width('100%')
        }, (minute: number): string => String(minute))
      }.width(48)
      Scroll() {
        Row({ space: 0 }) {
          ForEach($$.data.days, (day: TimetableDay, index: number) => {
            this.dayColumn({ day: day, data: $$.data, index: index })
          }, (day: TimetableDay): string => this.dayKey(day, $$.data))
        }
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.On).layoutWeight(1)
        .align(Alignment.TopStart)
    }.alignItems(VerticalAlign.Top).width('100%')
  }

  build() {
    Column({ space: 10 }) {
      Text('点击空白时段新增课程，点击课程编辑；左右滑动查看整周。')
        .fontSize(13).fontColor($r('app.color.muted')).width('100%')
      this.grid({ data: timetableData(this.courses, this.weekStart) })
    }.width('100%').onAreaChange((_old: Area, area: Area): void => { this.areaWidth = Number(area.width); })
  }
}
