import type { Task } from '../model/PlannerModels';
import { formatDate, MINUTE_MS } from '../logic/BeijingTime';
import { countdownDays } from '../logic/TaskCountdown';
import { Ui } from './PlannerControls';

const COLOR_NAMES: string[] = ['蓝色', '青绿', '金色', '珊瑚', '紫色', '湖蓝', '粉色', '草绿'];

export function taskAccent(index: number = 0): Resource {
  const colors: Resource[] = [$r('app.color.task_accent_0'), $r('app.color.task_accent_1'),
    $r('app.color.task_accent_2'), $r('app.color.task_accent_3'), $r('app.color.task_accent_4'),
    $r('app.color.task_accent_5'), $r('app.color.task_accent_6'), $r('app.color.task_accent_7')];
  return colors[index] ?? colors[0];
}

// A wider sheet fits all eight touch targets. Narrow sheets keep two balanced rows.
@Component
export struct PlannerPalette {
  @Prop names: string[] = COLOR_NAMES;
  @Prop selected: number = 0;
  @Prop busy: boolean = false;
  @Prop lightSwatch: boolean = false;
  swatch: (index: number) => Resource = (index: number): Resource => taskAccent(index);
  onChoose: (index: number) => void = (_index: number): void => {};

  build() {
    GridRow({ columns: { xs: 4, sm: 8 }, gutter: 4,
      breakpoints: { value: ['380vp'], reference: BreakpointsReference.ComponentSize } }) {
      ForEach(this.names, (name: string, index: number) => {
        GridCol() {
          Button({ type: ButtonType.Normal }) {
            Stack() {
              Text(this.selected === index ? '✓' : '').fontSize(17).fontWeight(FontWeight.Bold)
                .fontColor(this.lightSwatch ? $r('app.color.ink') : $r('app.color.surface'))
                .textAlign(TextAlign.Center).width(30).height(30).borderRadius(15)
                .backgroundColor(this.swatch(index))
            }.width(40).height(40).borderRadius(20)
              .border({ width: 2, color: this.selected === index ? $r('app.color.accent') : Color.Transparent })
          }.width('100%').height(Ui.touch).padding(0).borderRadius(Ui.controlRadius).backgroundColor(Color.Transparent)
            .accessibilityText(name + (this.selected === index ? '，已选择' : ''))
            .enabled(!this.busy).onClick((): void => this.onChoose(index))
        }
      }, (name: string): string => name)
    }.width('100%').constraintSize({ maxWidth: 440 })
  }
}

@Component
export struct TaskColorPicker {
  @Prop selected: number = 0;
  @Prop busy: boolean = false;
  onChoose: (index: number) => void = (_index: number): void => {};

  build() {
    PlannerPalette({ selected: this.selected, busy: this.busy, onChoose: (index: number): void => this.onChoose(index) })
  }
}

@Component
export struct TaskCountdownGrid {
  @Prop tasks: Task[] = [];
  @Prop nowMs: number = 0;
  @Prop busy: boolean = false;
  onOpen: (id: number) => void = (_id: number): void => {};

  private description(task: Task, days: number): string {
    if (task.completedAt != null) {
      return '完成于 ' + formatDate(Math.floor(task.completedAt / MINUTE_MS));
    }
    return days > 0 ? '还剩 ' + days + ' 天' : days < 0 ? '已逾期 ' + Math.abs(days) + ' 天' : '今天到期';
  }

  private countdownKey(task: Task): string {
    const day = task.completedAt != null ? 'done' : String(countdownDays(task.deadline, this.nowMs));
    return task.id + '/' + day + '/' + task.name + '/' + task.deadline + '/' + task.completedAt + '/' + task.colorIndex;
  }

  private metricColor(task: Task, days: number): Resource {
    if (days < 0) {
      return $r('app.color.danger');
    }
    return taskAccent(task.colorIndex);
  }

  @Builder
  private metric(task: Task, days: number) {
    if (task.completedAt != null) {
      Column({ space: 2 }) {
        Text('已完成').fontSize(Ui.title).fontWeight(FontWeight.Bold).fontColor($r('app.color.success'))
        Text(formatDate(Math.floor(Number(task.completedAt) / MINUTE_MS))).fontSize(Ui.caption)
          .fontColor($r('app.color.muted'))
      }.alignItems(HorizontalAlign.Start).constraintSize({ minHeight: 44 })
    } else if (days === 0) {
      Text('今天到期').fontSize(21).fontWeight(FontWeight.Bold).fontColor($r('app.color.warning'))
        .constraintSize({ minHeight: 44 })
    } else {
      Row({ space: 4 }) {
        Text(days > 0 ? '还剩' : '逾期').fontSize(Ui.caption)
          .fontColor(days > 0 ? $r('app.color.muted') : $r('app.color.danger')).margin({ bottom: 5 })
        Text(String(Math.abs(days))).minFontSize(14).maxFontSize(34).maxLines(1).flexShrink(1)
          .constraintSize({ maxWidth: '56%' }).fontWeight(FontWeight.Bold).fontColor(this.metricColor(task, days))
        Text('天').fontSize(Ui.body).fontWeight(FontWeight.Medium).fontColor(this.metricColor(task, days))
          .margin({ bottom: 5 })
      }.width('100%').alignItems(VerticalAlign.Bottom).constraintSize({ minHeight: 44 })
    }
  }

  @Builder
  private card(task: Task, days: number) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 8 }) {
        Text(task.name).width('100%').fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          .wordBreak(WordBreak.BREAK_WORD).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ minHeight: 42 }).align(Alignment.TopStart)
        this.metric(task, days)
        Row({ space: 4 }) {
          if (task.completedAt != null) {
            Text('截止').fontSize(12).fontColor($r('app.color.muted'))
          } else {
            Image($r('app.media.ui_course')).width(15).height(15).fillColor($r('app.color.muted')).accessibilityLevel('no')
          }
          Text(formatDate(task.deadline)).minFontSize(11).maxFontSize(Ui.caption).maxLines(1)
            .fontColor($r('app.color.muted')).layoutWeight(1)
          Image($r('app.media.ui_next')).width(14).height(14).fillColor($r('app.color.muted')).accessibilityLevel('no')
        }.width('100%')
      }.width('100%').padding({ left: 13, right: 10, top: 14, bottom: 14 }).alignItems(HorizontalAlign.Start)
    }.width('100%').padding(0).borderRadius(Ui.cardRadius)
      .backgroundColor($r('app.color.glass_surface'))
      .border({ radius: Ui.cardRadius, width: { left: 4, top: 1, right: 1, bottom: 1 },
        color: { left: taskAccent(task.colorIndex), top: $r('app.color.glass_border'),
          right: $r('app.color.glass_border'), bottom: $r('app.color.glass_border') } })
      .shadow({ radius: 10, color: $r('app.color.shadow'), offsetY: 3 })
      .accessibilityText(task.name + '，' + this.description(task, days) + '，截止日期 ' + formatDate(task.deadline) + '，查看任务详情')
      .enabled(!this.busy).onClick((): void => this.onOpen(task.id))
  }

  build() {
    GridRow({ columns: { xs: 1, sm: 2, md: 3, lg: 4 }, gutter: Ui.gap,
      breakpoints: { value: ['312vp', '540vp', '780vp'], reference: BreakpointsReference.ComponentSize } }) {
      ForEach(this.tasks, (task: Task) => {
        GridCol() {
          this.card(task, countdownDays(task.deadline, this.nowMs))
        }
      }, (task: Task): string => this.countdownKey(task))
    }.width('100%')
  }
}
